defmodule Firmowid.Invoicing.Digests.Email do
  @moduledoc """
  Transactional email delivery for KSeF invoice digests: the new cost invoices with
  their sellers, amounts, due dates and whether a bank transfer already matches them.
  The layout follows the "Maile" page of the Firmowid 3.0 Figma file.
  """

  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [font: 0, to_html: 1]
  import Firmowid.Mailer.Letter
  import Swoosh.Email, except: [assign: 3]

  alias Firmowid.Core.User
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Mailer

  @max_visible_invoices 3

  @trial_ended_heading "To ostatni taki mail"
  @trial_ended_text "Minęło 60 dni okresu próbnego. Na planie Free nie wysyłamy już maili o nowych " <>
                      "fakturach w KSeF ani o problemach z płatnościami ze Stripe. Faktury dalej " <>
                      "same pobierają się do Firmowida, a maile wrócą z planem Mini."

  @type invoice_summary :: %{
          optional(:top_suggestions) => [map()],
          optional(:matched?) => boolean()
        }

  @spec deliver_ksef_invoice_digest(User.t() | map(), [CostInvoice.t() | map()], keyword()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_ksef_invoice_digest(user, invoices, opts \\ []) do
    invoice_summaries = Keyword.get(opts, :invoice_summaries, %{})
    trial_ended? = Keyword.get(opts, :trial_ended?, false)

    email =
      new()
      |> to(to_string(user.email))
      |> from({"Firmowid", "piotr@firmowid.pl"})
      |> subject(digest_subject(length(invoices)))
      |> html_body(html_email(invoices, invoice_summaries, trial_ended?))
      |> text_body(text_email(invoices, invoice_summaries, trial_ended?))

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  @spec render_html([CostInvoice.t() | map()], keyword()) :: String.t()
  def render_html(invoices, opts \\ []) do
    html_email(
      invoices,
      Keyword.get(opts, :invoice_summaries, %{}),
      Keyword.get(opts, :trial_ended?, false)
    )
  end

  defp digest_subject(1), do: "Nowa faktura w Firmowidzie"

  defp digest_subject(count),
    do: "#{count} #{polish_form(count, "nowa faktura", "nowe faktury", "nowych faktur")} w Firmowidzie"

  defp html_email(invoices, invoice_summaries, trial_ended?) do
    rows = Enum.map(invoices, &row(&1, invoice_summary(invoice_summaries, &1)))
    visible = Enum.take(rows, @max_visible_invoices)
    invoices_url = url(~p"/fakturowanie")

    assigns = %{
      title: headline(length(rows)),
      intro: intro(rows),
      rows: visible,
      remaining: length(rows) - length(visible),
      button_label: if(length(rows) == 1, do: "Otwórz w Firmowidzie", else: "Otwórz faktury w Firmowidzie"),
      invoices_url: invoices_url,
      invoices_label: String.replace(invoices_url, ~r{^https?://}, ""),
      trial_ended?: trial_ended?,
      trial_ended_heading: @trial_ended_heading,
      trial_ended_text: @trial_ended_text,
      plans_url: url(~p"/ustawienia/abonament"),
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter title={@title} preheader={preheader(@rows, @remaining)}>
      <.paragraph>{typeset(@intro)}</.paragraph>

      <.heading margin="32px 0 20px">Do sprawdzenia</.heading>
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

      <%= if @trial_ended? do %>
        <.divider />
        <.heading margin="0 0 12px">{@trial_ended_heading}</.heading>
        <.paragraph>
          {typeset(@trial_ended_text)}
          <.text_link href={@plans_url}>Zobacz plany</.text_link>
        </.paragraph>
      <% end %>

      <:footer>
        <.footer_line>
          Jeśli przycisk nie działa, otwórz
          <.footer_link href={@invoices_url}>{@invoices_label}</.footer_link>
        </.footer_line>
        <.company_line home_url={@home_url} help_url={@help_url} />
        <.footer_line margin_bottom={0}>
          Dostajesz tę wiadomość, bo masz włączone powiadomienia o fakturach z KSeF.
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
    matched? = Map.get(summary, :matched?, false)

    %{
      seller: invoice_seller(invoice),
      items: items_line(Map.get(invoice, :items_list, [])),
      details: details_line(invoice),
      amount: Money.to_string!(invoice.amount),
      matched?: matched?,
      status: status(matched?, Map.get(summary, :top_suggestions, []))
    }
  end

  defp status(true, _suggestions), do: "Przelew dopasowany"
  defp status(false, []), do: "Bez przelewu"
  defp status(false, _suggestions), do: "Możliwy przelew"

  defp invoice_summary(invoice_summaries, invoice), do: Map.get(invoice_summaries, invoice.id, %{})

  defp headline(1), do: "Masz nową fakturę z KSeF"

  defp headline(count), do: "Masz #{count} #{polish_form(count, "nową fakturę", "nowe faktury", "nowych faktur")} z KSeF"

  defp intro(rows) do
    count = length(rows)
    unmatched = Enum.count(rows, &(not &1.matched?))
    "#{arrival(count)} #{matching(count, unmatched)}"
  end

  defp arrival(1), do: "W KSeF pojawiła się nowa faktura kosztowa."

  defp arrival(count) do
    verb = polish_form(count, "pojawiła się", "pojawiły się", "pojawiło się")

    "W KSeF #{verb} #{count} #{polish_form(count, "nowa faktura kosztowa", "nowe faktury kosztowe", "nowych faktur kosztowych")}."
  end

  defp matching(1, 1), do: "Nie ma jeszcze dopasowanego przelewu, więc sprawdź, czy nie czeka na zapłatę."

  defp matching(1, 0), do: "Ma już dopasowany przelew."

  defp matching(count, count),
    do: "Żadna nie ma jeszcze dopasowanego przelewu, więc sprawdź, czy któraś nie czeka na zapłatę."

  defp matching(_count, 0), do: "Wszystkie mają już dopasowany przelew."

  defp matching(_count, _unmatched),
    do: "Część nie ma jeszcze dopasowanego przelewu, więc sprawdź, czy któraś nie czeka na zapłatę."

  defp remaining_line(count) do
    verb = polish_form(count, "czeka", "czekają", "czeka")

    "Jeszcze #{count} #{polish_form(count, "faktura", "faktury", "faktur")} #{verb} w Firmowidzie."
  end

  defp preheader(rows, 0), do: rows |> Enum.map_join(", ", & &1.seller) |> Kernel.<>(".")

  defp preheader(rows, remaining), do: "#{Enum.map_join(rows, ", ", & &1.seller)} i jeszcze #{remaining}."

  defp invoice_seller(invoice), do: invoice.seller_display_name || invoice.seller || "(bez nazwy)"

  defp items_line([]), do: "Brak pozycji do podglądu"
  defp items_line([item]), do: item_label(item)

  defp items_line([item | others]) do
    count = length(others)

    "#{item_label(item)} i #{count} #{polish_form(count, "inna pozycja", "inne pozycje", "innych pozycji")}"
  end

  defp item_label(item) do
    name = Map.get(item, :name) || Map.get(item, "name") || "Pozycja bez nazwy"
    quantity = Map.get(item, :quantity) || Map.get(item, "quantity")
    if quantity, do: "#{name} × #{quantity}", else: name
  end

  defp details_line(invoice) do
    due_date = Map.get(invoice, :due_date)

    [
      Map.get(invoice, :invoice_identifier),
      due_date && "termin #{Calendar.strftime(due_date, "%d.%m.%Y")}"
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      parts -> Enum.join(parts, " · ")
    end
  end

  defp text_email(invoices, invoice_summaries, trial_ended?) do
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

    trial_ended =
      if trial_ended?,
        do: "\n\n#{@trial_ended_heading}\n\n#{@trial_ended_text}\nZobacz plany: #{url(~p"/ustawienia/abonament")}",
        else: ""

    """
    #{headline(length(rows))}

    #{intro(rows)}

    #{body}#{remaining_line}

    Otwórz w Firmowidzie: #{url(~p"/fakturowanie")}#{trial_ended}
    """
  end

  defp polish_form(1, one, _few, _many), do: one
  defp polish_form(count, _one, _few, many) when rem(count, 100) in 12..14, do: many
  defp polish_form(count, _one, few, _many) when rem(count, 10) in 2..4, do: few
  defp polish_form(_count, _one, _few, many), do: many
end
