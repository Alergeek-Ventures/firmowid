defmodule Firmowid.Invoicing.Digests.Email do
  @moduledoc """
  Transactional email delivery for KSeF invoice digests: the new cost invoices with
  their sellers, amounts, due dates and whether a bank transfer already matches them.
  The layout follows the "Maile" page of the Firmowid 3.0 Figma file. The email is in the
  recipient's language (`:locale`), Polish when they chose none.
  """

  use Gettext, backend: Firmowid.Gettext
  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [font: 0, to_html: 1]
  import Firmowid.Mailer.Letter
  import Swoosh.Email, except: [assign: 3]

  alias Firmowid.Core.User
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Mailer

  @max_visible_invoices 3

  @type invoice_summary :: %{
          optional(:top_suggestions) => [map()],
          optional(:matched?) => boolean()
        }

  @spec deliver_ksef_invoice_digest(User.t() | map(), [CostInvoice.t() | map()], keyword()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_ksef_invoice_digest(user, invoices, opts \\ []) do
    invoice_summaries = Keyword.get(opts, :invoice_summaries, %{})
    welcome_period_ended? = Keyword.get(opts, :welcome_period_ended?, false)
    lang = recipient_lang(Keyword.get(opts, :locale))
    idempotency_key = Keyword.get(opts, :idempotency_key)

    email =
      Gettext.with_locale(Firmowid.Gettext, lang, fn ->
        new()
        |> to(to_string(user.email))
        |> Mailer.from_notifications()
        |> subject(digest_subject(length(invoices)))
        |> html_body(html_email(invoices, invoice_summaries, welcome_period_ended?, lang))
        |> text_body(text_email(invoices, invoice_summaries, welcome_period_ended?))
        |> put_provider_option(:idempotency_key, idempotency_key)
      end)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  @spec render_html([CostInvoice.t() | map()], keyword()) :: String.t()
  def render_html(invoices, opts \\ []) do
    lang = recipient_lang(Keyword.get(opts, :locale))

    Gettext.with_locale(Firmowid.Gettext, lang, fn ->
      html_email(
        invoices,
        Keyword.get(opts, :invoice_summaries, %{}),
        Keyword.get(opts, :welcome_period_ended?, false),
        lang
      )
    end)
  end

  defp digest_subject(1), do: gettext("New invoice in Firmowid")

  defp digest_subject(count), do: ngettext("%{count} new invoice in Firmowid", "%{count} new invoices in Firmowid", count)

  defp html_email(invoices, invoice_summaries, welcome_period_ended?, lang) do
    rows = Enum.map(invoices, &row(&1, invoice_summary(invoice_summaries, &1)))
    visible = Enum.take(rows, @max_visible_invoices)
    invoices_url = url(~p"/fakturowanie")

    assigns = %{
      title: headline(length(rows)),
      intro: intro(rows),
      rows: visible,
      remaining: length(rows) - length(visible),
      button_label: if(length(rows) == 1, do: open_label(), else: gettext("Open the invoices in Firmowid")),
      invoices_url: invoices_url,
      invoices_label: String.replace(invoices_url, ~r{^https?://}, ""),
      welcome_period_ended?: welcome_period_ended?,
      lang: lang,
      plans_url: url(~p"/ustawienia/abonament"),
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter title={@title} preheader={preheader(@rows, @remaining)} lang={@lang}>
      <.paragraph>{typeset(@intro)}</.paragraph>

      <.heading margin="32px 0 20px">{gettext("To check")}</.heading>
      <%= for {row, index} <- Enum.with_index(@rows) do %>
        <.divider :if={index > 0} margin="24px 0" />
        <.invoice_row row={row} />
      <% end %>
      <.paragraph :if={@remaining > 0}>
        <span style="display:block; padding-top:24px;">{remaining_line(@remaining)}</span>
      </.paragraph>

      <%!-- font-size:0 drops the line box an inline button table would leave under itself. --%>
      <div style="padding-top:32px; font-size:0; line-height:0;">
        <.button href={@invoices_url}>{@button_label}</.button>
      </div>

      <%= if @welcome_period_ended? do %>
        <.divider />
        <.heading margin="0 0 12px">{welcome_period_ended_heading()}</.heading>
        <.paragraph>
          {typeset(welcome_period_ended_text())}
          <.text_link href={@plans_url}>{plans_label()}</.text_link>
        </.paragraph>
      <% end %>

      <:footer>
        <.footer_line>
          {gettext("If the button does not work, open")}
          <.footer_link href={@invoices_url}>{@invoices_label}</.footer_link>
        </.footer_line>
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext(
            "You receive this email because you have notifications about invoices from KSeF turned on."
          )}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  attr :row, :map, required: true

  # Phones get the amount and status under the description; the right-hand cell is
  # hidden there, so a long seller name keeps its width.
  defp invoice_row(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse;"
    >
      <tr>
        <td width="36" valign="top" style="width:36px; padding:0;">
          <.ksef_badge />
        </td>
        <td width="12" style="width:12px; padding:0; font-size:0; line-height:0;">&nbsp;</td>
        <td valign="top" style="padding:0;">
          <p
            class="ink"
            style={"margin:0; font-family:#{font()}; font-size:16px; line-height:20px; font-weight:500; color:#{ink()};"}
          >
            {@row.seller}
          </p>
          <p class="text" style={"margin:4px 0 0; #{paragraph_style()}"}>{@row.items}</p>
          <p
            :if={@row.details}
            style={"margin:4px 0 0; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}
          >
            {@row.details}
          </p>
          <div
            class="mobile-only"
            style="display:none; max-height:0; overflow:hidden; mso-hide:all; padding-top:8px;"
          >
            <span
              class="ink"
              style={"font-family:#{font()}; font-size:16px; line-height:24px; font-weight:500; color:#{ink()}; vertical-align:middle;"}
            >
              {@row.amount}
            </span>
            <span style="display:inline-block; width:8px;"></span>
            <.status_pill label={@row.status} />
          </div>
        </td>
        <td
          class="desktop-only"
          align="right"
          valign="top"
          style="padding:0 0 0 12px; white-space:nowrap;"
        >
          <p
            class="ink"
            style={"margin:0 0 8px; font-family:#{font()}; font-size:16px; line-height:20px; font-weight:500; color:#{ink()}; text-align:right;"}
          >
            {@row.amount}
          </p>
          <.status_pill label={@row.status} />
        </td>
      </tr>
    </table>
    """
  end

  # The library "Faktury" source badge: KSeF in rust on a rust tint, the "e" lighter.
  defp ksef_badge(assigns) do
    ~H"""
    <table
      role="presentation"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:separate;"
    >
      <tr>
        <td
          width="36"
          height="24"
          align="center"
          valign="middle"
          bgcolor="#E6D7CE"
          style={"width:36px; height:24px; padding:0; background:#E6D7CE; border-radius:2px; text-align:center; font-family:#{font()}; font-size:10px; line-height:16px; font-weight:600; color:#77330C;"}
        >
          KS<span style="color:#D2936D;">e</span>F
        </td>
      </tr>
    </table>
    """
  end

  attr :label, :string, required: true

  defp status_pill(assigns) do
    ~H"""
    <span
      class="ink subtle"
      style={"display:inline-block; height:24px; padding:0 8px; border-radius:12px; background:#{subtle()}; font-family:#{font()}; font-size:14px; line-height:24px; font-weight:500; color:#{ink()}; white-space:nowrap; vertical-align:middle;"}
    >
      {@label}
    </span>
    """
  end

  defp row(invoice, summary) do
    state = state(invoice, summary)

    %{
      seller: invoice_seller(invoice),
      items: items_line(Map.get(invoice, :items_list, [])),
      details: details_line(invoice),
      amount: Money.to_string!(invoice.amount),
      state: state,
      status: status_label(state)
    }
  end

  # A positive amount is never to be paid: the seller refunds it, or a correction lowers the invoice
  # it belongs to, which may itself still wait for payment.
  defp state(invoice, summary) do
    cond do
      Map.get(summary, :matched?, false) ->
        :matched

      Money.positive?(invoice.effective_amount) and
          invoice.invoice_type in [:kor, :kor_zal, :kor_roz] ->
        :correction

      Money.positive?(invoice.effective_amount) ->
        :refund

      Map.get(summary, :top_suggestions, []) == [] ->
        :no_transfer

      true ->
        :possible_transfer
    end
  end

  defp status_label(:matched), do: gettext("Transfer matched")
  defp status_label(:correction), do: gettext("Correction")
  defp status_label(:refund), do: gettext("Expected refund")
  defp status_label(:no_transfer), do: gettext("No transfer")
  defp status_label(:possible_transfer), do: gettext("Possible transfer")

  defp invoice_summary(invoice_summaries, invoice), do: Map.get(invoice_summaries, invoice.id, %{})

  defp headline(1), do: gettext("You have a new invoice from KSeF")

  defp headline(count),
    do: ngettext("You have %{count} new invoice from KSeF", "You have %{count} new invoices from KSeF", count)

  defp intro(rows) do
    count = length(rows)
    unmatched = Enum.count(rows, &(&1.state != :matched))
    waiting? = Enum.any?(rows, &(&1.state in [:no_transfer, :possible_transfer]))

    matching =
      if unmatched > 0 and not waiting?,
        do: nothing_to_pay(count),
        else: matching(count, unmatched)

    "#{arrival(count)} #{matching}"
  end

  defp nothing_to_pay(1), do: gettext("There is nothing to pay on it.")
  defp nothing_to_pay(_count), do: gettext("There is nothing to pay on any of them.")

  defp arrival(1), do: gettext("A new cost invoice has arrived in KSeF.")

  defp arrival(count),
    do:
      ngettext(
        "%{count} new cost invoice has arrived in KSeF.",
        "%{count} new cost invoices have arrived in KSeF.",
        count
      )

  defp matching(1, 1), do: gettext("It has no matching transfer yet, so check whether it is waiting to be paid.")

  defp matching(1, 0), do: gettext("It already has a matching transfer.")

  defp matching(count, count),
    do: gettext("None of them has a matching transfer yet, so check whether any of them is waiting to be paid.")

  defp matching(_count, 0), do: gettext("All of them already have a matching transfer.")

  defp matching(_count, _unmatched),
    do: gettext("Some have no matching transfer yet, so check whether any of them is waiting to be paid.")

  defp remaining_line(count),
    do:
      ngettext("%{count} more invoice is waiting in Firmowid.", "%{count} more invoices are waiting in Firmowid.", count)

  defp preheader(rows, 0), do: rows |> Enum.map_join(", ", & &1.seller) |> Kernel.<>(".")

  defp preheader(rows, remaining),
    do:
      gettext("%{sellers} and %{remaining} more.", sellers: Enum.map_join(rows, ", ", & &1.seller), remaining: remaining)

  defp invoice_seller(invoice), do: invoice.seller_display_name || invoice.seller || gettext("(no name)")

  defp items_line([]), do: gettext("No items to preview")
  defp items_line([item]), do: item_label(item)

  defp items_line([item | others]),
    do:
      ngettext("%{item} and %{count} other item", "%{item} and %{count} other items", length(others),
        item: item_label(item)
      )

  defp item_label(item) do
    name = Map.get(item, :name) || Map.get(item, "name") || gettext("Unnamed item")
    quantity = Map.get(item, :quantity) || Map.get(item, "quantity")
    if quantity, do: "#{name} × #{quantity}", else: name
  end

  defp details_line(invoice) do
    due_date = Map.get(invoice, :due_date)

    [
      Map.get(invoice, :invoice_identifier),
      due_date && gettext("due %{date}", date: Calendar.strftime(due_date, "%d.%m.%Y"))
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      parts -> Enum.join(parts, " · ")
    end
  end

  defp text_email(invoices, invoice_summaries, welcome_period_ended?) do
    rows = Enum.map(invoices, &row(&1, invoice_summary(invoice_summaries, &1)))
    visible = Enum.take(rows, @max_visible_invoices)
    remaining = length(rows) - length(visible)

    body =
      Enum.map_join(visible, "\n\n", fn row ->
        [row.seller, row.items, row.details, "#{row.amount} · #{row.status}"]
        |> Enum.reject(&is_nil/1)
        |> Enum.join("\n")
      end)

    remaining_line = if remaining > 0, do: "\n\n" <> remaining_line(remaining), else: ""

    welcome_period_ended =
      if welcome_period_ended?,
        do:
          "\n\n#{welcome_period_ended_heading()}\n\n#{welcome_period_ended_text()}\n" <>
            "#{plans_label()}: #{url(~p"/ustawienia/abonament")}",
        else: ""

    """
    #{headline(length(rows))}

    #{intro(rows)}

    #{body}#{remaining_line}

    #{open_label()}: #{url(~p"/fakturowanie")}#{welcome_period_ended}
    """
  end

  defp open_label, do: gettext("Open in Firmowid")

  defp plans_label, do: gettext("See the plans")

  defp welcome_period_ended_heading, do: gettext("This is the last of these emails")

  defp welcome_period_ended_text,
    do:
      gettext(
        "The first 60 days, when every plan gets these emails, are over. On the Free plan we no longer send emails about new invoices in KSeF or about problems with payments from Stripe. Invoices still download to Firmowid on their own, and the emails will come back with the Mini plan."
      )
end
