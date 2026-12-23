defmodule Firmowid.Invoicing.SalesInvoice.EmailRequestLimits do
  @moduledoc """
  How many invoices a company may e-mail on request, so nobody uses Firmowid to send spam.

  Only requests count (`SalesInvoiceEmailRequest`), also those still queued or failed. The e-mails
  Firmowid sends by itself, after issuing and as payment reminders, neither count nor are limited.
  An invoice is counted whatever address it went to. A company is new for its first days in
  Firmowid, whatever its plan.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceEmailRequest
  alias Firmowid.Scope

  # Every limit of e-mails sent on request; a day is the last 24 hours.
  @invoice_total 3
  @invoice_daily 1
  @company_daily 20
  @new_company_daily 3
  @new_company_days 30

  @doc """
  Whether the invoice may be e-mailed on request now, or why not and since when, in the user's
  language. The `earlier` invoices, given by their ids, count as e-mailed a moment before it.
  `scope` is the invoice processor's.
  """
  @spec check(SalesInvoice.t(), [Ash.UUID.t()], Scope.t()) ::
          :ok | {:limited, String.t()} | {:error, term()}
  def check(invoice, earlier, scope), do: check(invoice, earlier, scope, Organization)

  @doc """
  Checks the limits and records the request of `user_id`, in the transaction that queues the e-mail.

  It locks the company's row first, so of several requests at once each counts the ones before it.
  """
  @spec claim(SalesInvoice.t(), Ash.UUID.t(), Scope.t()) ::
          :ok | {:limited, String.t()} | {:error, term()}
  def claim(invoice, user_id, scope) do
    with :ok <- check(invoice, [], scope, Ash.Query.lock(Organization, "FOR NO KEY UPDATE")),
         {:ok, _request} <-
           SalesInvoiceEmailRequest.create(
             %{sales_invoice_id: invoice.id, requested_by_id: user_id},
             scope: scope
           ),
         do: :ok
  end

  defp check(invoice, earlier, scope, organization_query) do
    now = DateTime.utc_now()
    day_ago = DateTime.shift(now, day: -1)

    with {:ok, organization} <-
           Core.get_organization(scope.tenant, query: organization_query, scope: scope),
         {:ok, saved} <-
           SalesInvoiceEmailRequest.list_counted(invoice.id, day_ago, scope: scope) do
      requests = Enum.map(earlier, &%{sales_invoice_id: &1, inserted_at: now}) ++ saved
      established_at = DateTime.shift(organization.inserted_at, day: @new_company_days)
      new? = DateTime.after?(established_at, now)
      of_invoice = Enum.filter(requests, &(&1.sales_invoice_id == invoice.id))
      daily = Enum.filter(requests, &DateTime.after?(&1.inserted_at, day_ago))
      daily_of_invoice = Enum.filter(of_invoice, &(&1 in daily))

      cond do
        new? and is_nil(invoice.ksef_number) ->
          limited(only_accepted_by_ksef(invoice, time(established_at)))

        length(of_invoice) >= @invoice_total ->
          limited(
            gettext(
              "This invoice reached its limit of e-mails sent on request: %{limit} in total. It cannot be sent again.",
              limit: @invoice_total
            )
          )

        length(daily_of_invoice) >= @invoice_daily ->
          limited(
            gettext(
              "This invoice was already e-mailed on request in the last 24 hours. It can be sent again from %{time}.",
              time: next_at(daily_of_invoice, @invoice_daily)
            )
          )

        new? and length(daily) >= @new_company_daily ->
          limited(
            gettext(
              "For its first %{days} days in Firmowid a company has a lower limit of invoices e-mailed on request: %{limit} in 24 hours. The next one can be sent from %{time}.",
              days: @new_company_days,
              limit: @new_company_daily,
              time: next_at(daily, @new_company_daily)
            )
          )

        length(daily) >= @company_daily ->
          limited(
            gettext(
              "The company reached its limit of invoices e-mailed on request: %{limit} in 24 hours. The next one can be sent from %{time}.",
              limit: @company_daily,
              time: next_at(daily, @company_daily)
            )
          )

        true ->
          :ok
      end
    end
  end

  # KSeF never gets an invoice issued outside it, so that one can only wait.
  defp only_accepted_by_ksef(%{ksef_exemption: nil}, time) do
    gettext(
      "For its first %{days} days in Firmowid a company can e-mail on request only invoices accepted by KSeF. This one can be sent once KSeF accepts it, or from %{time}.",
      days: @new_company_days,
      time: time
    )
  end

  defp only_accepted_by_ksef(_issued_outside_ksef, time) do
    gettext(
      "For its first %{days} days in Firmowid a company can e-mail on request only invoices accepted by KSeF. This one was issued outside KSeF, so it can be sent from %{time}.",
      days: @new_company_days,
      time: time
    )
  end

  defp limited(reason) do
    {:limited,
     reason <>
       " " <>
       gettext(
         "The limit keeps Firmowid from being used for spam. You can still download the PDF or give the client the invoice link."
       )}
  end

  # With `limit` requests in a day, newest first, a place frees up a day after the last one counted.
  # Requests are timed to the second, so the shown minute is the next full one.
  defp next_at(requests, limit),
    do: requests |> Enum.at(limit - 1) |> Map.fetch!(:inserted_at) |> DateTime.shift(day: 1) |> time()

  defp time(datetime) do
    datetime
    |> DateTime.shift(second: 59)
    |> DateTime.shift_zone!("Europe/Warsaw")
    |> Calendar.strftime("%d.%m.%Y %H:%M")
  end
end
