defmodule FirmowidWeb.Inbox.Utilities.Queue.Connections do
  @moduledoc """
  The connections that stopped working or are about to: KSeF, the bank accounts and Stripe.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  # A token never renews itself, and moving to a certificate takes a signature from the owner.
  @token_notice_days 30

  @doc "The connections to repair or renew."
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today), do: ksef_items(scope, today) ++ bank_items(scope, today) ++ stripe_fetch_items(scope)

  defp ksef_items(scope, today) do
    case Ksef.connection_status(scope: scope) do
      {:ok, %{status: status}} when status in [:disconnected, :expired] ->
        [
          %{
            id: "ksef-#{status}",
            section: :fix,
            category: :settings,
            permanent?: true,
            icon: "unplug",
            title: gettext("KSeF is not fetching invoices"),
            context:
              if(status == :expired,
                do: gettext("The access has expired"),
                else: gettext("It is not connected")
              ),
            facts: [
              %{
                label: gettext("Sales"),
                value: gettext("you cannot issue invoices to companies")
              },
              %{
                label: gettext("Costs"),
                value: gettext("new invoices do not arrive on their own")
              }
            ],
            person: nil,
            action: if(status == :expired, do: gettext("Renew"), else: gettext("Connect")),
            href: SettingsNavigation.canonical_path(:ksef)
          }
        ]

      {:ok, %{status: :connected, auth_method: :token, expires_on: %Date{} = expires_on}} ->
        if Date.diff(expires_on, today) in 0..@token_notice_days,
          do: [expiring_ksef_token_item(expires_on, today)],
          else: []

      {:ok, %{status: :connected, expires_on: %Date{} = expires_on}} ->
        if expires_soon?(expires_on, today), do: [expiring_ksef_item(expires_on, today)], else: []

      {:ok, _other} ->
        []
    end
  end

  defp expiring_ksef_item(expires_on, today) do
    %{
      id: "ksef-expires-#{expires_on}",
      section: Item.section_by_due(expires_on, today),
      category: :settings,
      due_on: expires_on,
      icon: "unplug",
      title:
        gettext("The KSeF certificate expires on %{date}",
          date: Calendar.strftime(expires_on, "%d.%m")
        ),
      context: gettext("Without it you cannot issue invoices"),
      person: nil,
      action: gettext("Renew"),
      href: SettingsNavigation.canonical_path(:ksef)
    }
  end

  defp expiring_ksef_token_item(expires_on, today) do
    Map.merge(expiring_ksef_item(expires_on, today), %{
      title:
        gettext("Firmowid supports the KSeF token until %{date}",
          date: Calendar.strftime(expires_on, "%d.%m")
        ),
      context: gettext("After that you need a certificate to issue invoices"),
      action: gettext("Switch to a certificate")
    })
  end

  defp bank_items(scope, today) do
    {stopped, syncing} =
      [scope: scope, load: [:sync_stopped?, :latest_successful_sync_at, :requisition]]
      |> Finances.list_bank_accounts!()
      |> Enum.split_with(& &1.sync_stopped?)

    Enum.map(stopped, &stopped_bank_item/1) ++ expiring_bank_items(syncing, today)
  end

  defp stopped_bank_item(account) do
    %{
      id: "bank-#{account.id}",
      section: :fix,
      category: :settings,
      permanent?: true,
      icon: "landmark",
      bank: account,
      title:
        gettext("%{account} is not fetching transactions",
          account: account.name || account.institution_name
        ),
      context: last_sync_context(account.latest_successful_sync_at),
      facts: [
        %{
          label: gettext("Effect"),
          value: gettext("new transfers from this account do not show")
        },
        %{
          label: gettext("What to do"),
          value: gettext("log in to the bank and confirm the access")
        }
      ],
      person: nil,
      action: gettext("Renew"),
      href: SettingsNavigation.canonical_path(:bank_accounts)
    }
  end

  # One consent covers every account of a bank connected with it.
  defp expiring_bank_items(accounts, today) do
    accounts
    |> Enum.filter(&match?(%{requisition: %{access_expires_at: %DateTime{}}}, &1))
    |> Enum.uniq_by(& &1.requisition_id)
    |> Enum.map(&{&1, LocalDate.of(&1.requisition.access_expires_at)})
    |> Enum.filter(fn {_account, expires_on} -> expires_soon?(expires_on, today) end)
    |> Enum.map(fn {account, expires_on} ->
      %{
        id: "bank-expires-#{account.requisition_id}",
        section: Item.section_by_due(expires_on, today),
        category: :settings,
        due_on: expires_on,
        icon: "landmark",
        bank: account,
        title:
          gettext("The consent for %{bank} expires on %{date}",
            bank: account.institution_name || account.name,
            date: Calendar.strftime(expires_on, "%d.%m")
          ),
        context: gettext("Without it new transactions do not arrive"),
        person: nil,
        action: gettext("Renew"),
        href: SettingsNavigation.canonical_path(:bank_accounts)
      }
    end)
  end

  # An access about to end shows on the last working day before it, when renewing it still
  # leaves no gap. Until then nothing asks for it: KSeF certificates renew themselves a month ahead,
  # so one that got this far did not. KSeF tokens have their own, longer notice.
  defp expires_soon?(expires_on, today) do
    not Date.before?(expires_on, today) and
      not Date.before?(today, LocalDate.working_day_before(expires_on))
  end

  defp last_sync_context(nil), do: gettext("None fetched yet")

  defp last_sync_context(at) do
    gettext("The last ones are from %{date}", date: Calendar.strftime(at, "%d.%m"))
  end

  # Firmowid cannot read the payments: no new payment gets its invoice until a check succeeds.
  defp stripe_fetch_items(scope) do
    case Invoicing.get_stripe_connection!(scope: scope) do
      %{fetch_error: error} = connection when is_binary(error) ->
        [
          %{
            id: "stripe-fetch-#{DateTime.to_unix(connection.fetch_failed_at)}",
            section: :fix,
            category: :settings,
            permanent?: true,
            icon: "credit-card",
            title: gettext("Stripe is not fetching payments"),
            context:
              gettext("since %{time}; new payments wait for their invoices",
                time:
                  connection.fetch_failed_at
                  |> DateTime.shift_zone!("Europe/Warsaw")
                  |> Calendar.strftime("%d.%m.%Y, %H:%M")
              ),
            person: nil,
            action: gettext("Check"),
            href: SettingsNavigation.stripe_history_path(:all, "stripe-fetch-error")
          }
        ]

      _connection_or_nil ->
        []
    end
  end
end
