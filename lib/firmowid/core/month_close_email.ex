defmodule Firmowid.Core.MonthCloseEmail do
  @moduledoc """
  The three emails from Stanisław that teach a company to close its month in the inbox
  (`FirmowidWeb.Inbox.Utilities.Queue`): the first explains it, the second reminds of it and
  the third says it is the last one and leaves a rhythm to keep.

  Each shows what the inbox holds for the company's books, looking like the inbox and with the
  reason under every item. The first adds the kinds of items the company does not have now. Without
  KSeF or a bank account there is nothing to compare, so the email shows only the kinds of
  items and leads to what is missing. It is in the recipient's language (`locale`), Polish
  when they chose none.

  Mail clients show neither the app's components nor SVG, so the rows are drawn again here
  and their icons are pictures in `priv/static/images/email/inbox`: one per icon and side of
  the books' items, and one per bank badge.

  `build/3` returns the email without sending it; `Firmowid.Guidance.MonthClose` reads the
  items and decides the variant and when it goes out.
  """

  use Gettext, backend: Firmowid.Gettext
  use Firmowid.Mailer.Letter

  import FirmowidUI.Components.Link

  alias Firmowid.LocalDate
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.BankBadges

  @booking_url "https://cal.com/stanislawmadej/firmowid-onboarding"

  # The rows shown of a section, and of a group opened under its row; the rest is counted.
  @section_rows 3
  @group_rows 2

  # The inbox's colours: the panel, an opened group, secondary text, the button's border and
  # money coming in.
  @white "#FFFFFF"
  @panel "#F5F5F5"
  @opened "#FAFAFA"
  @secondary "#707070"
  @border "#E4E4E4"
  @income "#455E5E"

  # The calendar's days: the first ten, the days to look in, and the others.
  @rust_600 "#9C5D39"
  @teal_300 "#8BC9C9"
  @day "#EEEEEE"

  @css """
  @media (prefers-color-scheme: dark) {
    .row { background: #1A1A1A !important; }
    .opened { background: #242424 !important; border-color: #303030 !important; }
    .secondary { color: #B5B5B5 !important; }
    .income { color: #8BC9C9 !important; }
  }
  @media only screen and (max-width: 640px) {
    .section-gap { padding-left: 12px !important; }
    .person { display: block !important; margin-left: 0 !important; overflow: hidden; text-overflow: ellipsis; }
    .row-button { display: none !important; }
    .panel { padding: 12px !important; }
  }
  """

  @type stage :: :introduction | :reminder | :last_reminder

  @typedoc """
  What the email shows on `today`: the inbox's items of the books by section, as each
  recipient sees them, by email address; none of them; or the connection still missing.
  """
  @type content ::
          %{
            variant: :items,
            today: Date.t(),
            sections: %{String.t() => [{Item.section(), [Item.t()]}]}
          }
          | %{variant: :nothing_waits | :connect_ksef | :connect_bank, today: Date.t()}

  @doc "Builds the email of the given `stage` for `recipient`."
  @spec build(
          %{
            required(:email) => String.t(),
            required(:first_name) => String.t() | nil,
            required(:locale) => :pl | :en | :uk | nil
          },
          stage(),
          content()
        ) :: Swoosh.Email.t()
  def build(recipient, stage, %{today: today} = content) do
    {variant, sections} = shown(content, recipient)

    stanislaw_email(recipient, fn lang, greeting ->
      month = Item.closing_month(today)

      letter = %{
        lang: lang,
        greeting: greeting,
        preheader: preheader(stage, variant),
        intro: intro(stage, variant, month),
        missing: missing(variant),
        caption: gettext("Your company · %{period}", period: month_name(month)),
        headline: headline(stage, variant, month, Enum.flat_map(sections, &elem(&1, 1))),
        sections: Enum.map(sections, &section(&1, stage, today)),
        examples_title:
          if(variant == :items,
            do: gettext("The Inbox will also hold items like these"),
            else: gettext("The Inbox will show you items like these")
          ),
        examples: examples(stage, variant, sections),
        rhythm: if(stage == :last_reminder, do: rhythm_of(today)),
        note: note(stage, variant, month, today),
        button: button_of(variant),
        booking_text:
          gettext(
            "Would you rather go through it together? Book 15 minutes, and I will show you closing the month on a demo account."
          ),
        booking_label: gettext("Pick a time")
      }

      {subject(stage, variant, month), letter |> html() |> to_html(), plain_text(letter)}
    end)
  end

  # A recipient may see none of the items others see.
  defp shown(%{variant: :items, sections: sections}, %{email: email}) do
    case Map.fetch!(sections, email) do
      [] -> {:nothing_waits, []}
      sections -> {:items, sections}
    end
  end

  defp shown(%{variant: variant}, _recipient), do: {variant, []}

  defp subject(:last_reminder, _variant, month),
    do: gettext("%{month} closed? This is the last reminder", month: capitalized(month))

  defp subject(_stage, :nothing_waits, month),
    do: gettext("%{month}: the Inbox shows nothing missing", month: capitalized(month))

  defp subject(:introduction, _variant, month),
    do: gettext("Closing %{month}? See which invoices are missing", month: month_name(month))

  defp subject(:reminder, _variant, month),
    do: gettext("%{month}: what is missing to close it?", month: capitalized(month))

  defp preheader(_stage, :connect_ksef), do: gettext("Connect KSeF, and the Inbox will compare transfers with invoices.")

  defp preheader(_stage, :connect_bank),
    do: gettext("Connect the account, and the Inbox will compare transfers with invoices.")

  defp preheader(:last_reminder, _variant),
    do: gettext("The Inbox keeps watching invoices and transfers. A steady rhythm is enough.")

  defp preheader(:reminder, :items), do: gettext("Transfers without invoices, invoices without transfers and pro formas.")

  defp preheader(_stage, _variant), do: gettext("The Inbox compared your transfers with your invoices.")

  defp intro(:introduction, :items, month) do
    gettext(
      "The Inbox compares transfers with invoices and shows which transfer has no invoice and which invoice has no transfer. Go through this list to close %{month}.",
      month: month_name(month)
    )
  end

  defp intro(:introduction, _variant, _month) do
    gettext(
      "The Inbox compares transfers with invoices and shows which transfer has no invoice and which invoice has no transfer."
    )
  end

  defp intro(:reminder, :items, month) do
    gettext("Time to close %{month}. This is what waits in your Inbox and why:",
      month: month_name(month)
    )
  end

  defp intro(:reminder, _variant, month) do
    gettext(
      "Time to close %{month}. The Inbox shows which transfer has no invoice and which invoice has no transfer.",
      month: month_name(month)
    )
  end

  defp intro(:last_reminder, variant, _month) when variant in [:connect_ksef, :connect_bank] do
    gettext(
      "This is my last email about closing the month. The Inbox can catch transfers without invoices and invoices without transfers for you."
    )
  end

  defp intro(:last_reminder, _variant, _month) do
    gettext(
      "This is my last email about closing the month. The Inbox will keep catching transfers without invoices and invoices without transfers, and you look into it in a steady rhythm."
    )
  end

  defp missing(:connect_ksef),
    do: gettext("Start by connecting KSeF. Without it, the Inbox does not see your cost invoices.")

  defp missing(:connect_bank) do
    gettext(
      "Start by connecting your bank. Without it, the Inbox does not know which invoices are paid and which transfers miss an invoice."
    )
  end

  defp missing(_variant), do: nil

  defp headline(_stage, variant, _month, _items) when variant in [:connect_ksef, :connect_bank], do: nil

  # The inbox may still hold transfers of earlier months, which the email leaves out.
  defp headline(_stage, :nothing_waits, month, _items),
    do: gettext("Nothing for %{month} waits for you in the Inbox", month: month_name(month))

  defp headline(:reminder, :items, _month, items), do: to_settle(items)

  defp headline(_stage, :items, _month, items) do
    kinds = Enum.frequencies_by(items, &kind/1)

    case {kinds[:missing_invoice], kinds[:unpaid]} do
      {nil, nil} ->
        to_settle(items)

      {transfers, nil} ->
        Queue.group_title("missing-invoices", transfers)

      {nil, invoices} ->
        unpaid(invoices)

      {transfers, invoices} ->
        gettext("%{transfers} and %{invoices}",
          transfers: Queue.group_title("missing-invoices", transfers),
          invoices: unpaid(invoices)
        )
    end
  end

  defp to_settle(items), do: ngettext("%{count} item to settle", "%{count} items to settle", length(items))

  defp unpaid(count), do: ngettext("%{count} invoice without a transfer", "%{count} invoices without a transfer", count)

  # The kinds the email explains; the others only show in their section.
  defp kind(%{id: "missing-invoice-" <> _id}), do: :missing_invoice
  defp kind(%{decisions: [%{action: :confirm_match} | _]}), do: :match
  defp kind(%{id: "overdue-sales-" <> _id}), do: :unpaid
  defp kind(%{id: "overdue-cost-" <> _id}), do: :unpaid
  defp kind(%{id: "due-cost-" <> _id}), do: :unpaid
  defp kind(%{id: "pro-forma-paid-" <> _id}), do: :paid_pro_forma
  defp kind(_item), do: nil

  # A section with as many rows as fit; items of one group share a row, as in the inbox. The
  # transfers without an invoice come first, as the email is mostly about them.
  defp section({section, items}, stage, today) do
    {shown, rest} =
      items
      |> Enum.sort_by(&(kind(&1) != :missing_invoice))
      |> Enum.chunk_by(&(group_id(&1) || &1.id))
      |> Enum.split(@section_rows)

    %{
      title: Queue.section_label(section, today),
      count: length(items),
      rows: Enum.map(shown, &row(&1, stage, today)),
      more: rest |> Enum.concat() |> length() |> more()
    }
  end

  defp row([item], _stage, today) do
    %{
      tile: tile(item),
      title: item.title,
      person: item.person,
      reason: reason(item, today),
      amount: item[:amount],
      income?: item[:income?] == true,
      button: %{
        # A decision is taken in the inbox, so the email only leads to it.
        label: if(Queue.primary_decision(item), do: gettext("Check"), else: item.action),
        url: if(item[:href], do: FirmowidWeb.Core.Endpoint.url() <> item.href, else: inbox_url()),
        grey?: item.section == :today
      }
    }
  end

  defp row([item | _] = items, stage, today) do
    group = group_id(item)
    open? = group == "missing-invoices" and stage == :introduction
    {shown, rest} = Enum.split(items, @group_rows)

    Map.merge(
      example("arrow-left-right", Queue.group_title(group, length(items)), group_reason(group)),
      %{
        person: names(items),
        reason: if(open?, do: nil, else: group_reason(group)),
        rows: if(open?, do: Enum.map(shown, &row([&1], stage, today)), else: []),
        more: if(open?, do: more(length(rest)))
      }
    )
  end

  # Old costs keep rows of their own: an email cannot unfold them.
  defp group_id(item) do
    case Queue.group_id(item) do
      "old-costs" -> nil
      group -> group
    end
  end

  defp group_reason("missing-invoices"), do: gettext("Add the invoice, or mark that there will be none.")

  defp group_reason("matches"), do: confirm_reason()

  defp confirm_reason,
    do: gettext("Compare the transfer with the invoice and click “%{confirm}”.", confirm: gettext("Confirm"))

  # The first two names; the others are counted.
  defp names(items) do
    case items |> Enum.map(& &1.person) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [_, _, _ | _] = names ->
        {shown, rest} = Enum.split(names, 2)

        ngettext("%{names} and %{count} other", "%{names} and %{count} others", length(rest),
          names: Enum.join(shown, ", ")
        )

      names ->
        Enum.join(names, ", ")
    end
  end

  defp more(0), do: nil
  defp more(count), do: ngettext("and %{count} more item", "and %{count} more items", count)

  # Why the item is in the inbox, as the modules under `Queue` decide it.
  defp reason(%{id: "missing-invoice-" <> _id} = item, today) do
    gettext("Paid on %{date}, and Firmowid has no invoice for it.",
      date: short_date(item.paid_on, today)
    )
  end

  defp reason(%{id: "pro-forma-paid-" <> _id}, _today),
    do: gettext("The client paid the pro forma, and there is no invoice yet.")

  defp reason(%{id: "pro-forma-unpaid-" <> _id}, _today),
    do: gettext("Its payment date has passed. If the client gave up, delete it.")

  defp reason(%{decisions: [%{action: :confirm_match} | _]}, _today), do: confirm_reason()

  defp reason(%{decisions: [%{action: :confirm_expected_payment} | _]}, _today) do
    gettext("Check whether it is this payment and click “%{confirm}”.",
      confirm: gettext("Confirm")
    )
  end

  defp reason(%{due_on: %Date{} = due_on} = item, today) do
    date = short_date(due_on, today)

    cond do
      item.category == :sales ->
        gettext("It was due on %{date}, and the payment is not in the account.", date: date)

      Date.before?(due_on, today) ->
        gettext("It was due on %{date}, and there is no transfer in the account.", date: date)

      true ->
        gettext("It is due on %{date}, and there is no transfer in the account.", date: date)
    end
  end

  defp reason(item, _today), do: item.context

  # The kinds of items the company does not have now: in the first email, or whenever there is
  # no list of its own to show.
  defp examples(:introduction, :items, sections) do
    present =
      for {_section, items} <- sections, item <- items, into: MapSet.new(), do: kind(item)

    for {kind, example} <- examples(), not MapSet.member?(present, kind), do: example
  end

  defp examples(_stage, :items, _sections), do: []
  defp examples(stage, :nothing_waits, _sections) when stage != :introduction, do: []
  defp examples(_stage, _variant, _sections), do: Enum.map(examples(), &elem(&1, 1))

  defp examples do
    [
      missing_invoice:
        example(
          "arrow-left-right",
          gettext("Transfer without an invoice"),
          gettext("It was paid, and Firmowid has no invoice for it.")
        ),
      unpaid:
        example(
          "file-chart-column-sales",
          gettext("Invoice without a transfer"),
          gettext("Its payment date has passed, and the payment is not in the account.")
        ),
      match:
        example(
          "arrow-left-right",
          gettext("A transfer matches an invoice"),
          gettext("The number and the amount agree. Click “%{confirm}”.",
            confirm: gettext("Confirm")
          )
        ),
      paid_pro_forma:
        example(
          "file-chart-column-sales",
          gettext("Issue an invoice for the payment"),
          gettext("The client paid the pro forma, so an invoice has to be issued.")
        )
    ]
  end

  # A row that only explains: without an amount or a button.
  defp example(tile, title, reason),
    do: %{tile: tile, title: title, person: nil, reason: reason, amount: nil, income?: false, button: nil}

  defp tile(%{bank: %{} = bank}), do: "bank-" <> bank_slug(BankBadges.badge_for_institution(bank))
  defp tile(item), do: "#{item.icon}-#{item.side}"

  defp bank_slug(badge), do: badge |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")

  defp note(:introduction, :items, _month, _today) do
    gettext("Click an item in the Inbox to see its details. Put one that can wait aside for later.") <>
      " " <> gettext("Transfers without invoices stay in the Inbox until someone settles them.")
  end

  defp note(:last_reminder, variant, month, today) when variant in [:items, :nothing_waits] do
    gettext("An empty Inbox on %{date} means that %{month} is closed.",
      month: month_name(month),
      date: closing_day(today)
    )
  end

  defp note(_stage, variant, _month, today) when variant in [:items, :nothing_waits] do
    gettext(
      "Look into it once more by %{date}. The Inbox waits 7 days after a transfer for an invoice from KSeF, so the last missing ones may still show up.",
      date: closing_day(today)
    )
  end

  defp note(_stage, _variant, _month, _today), do: nil

  # The steady rhythm of the last email: the month's days and what to do on them.
  defp rhythm_of(today) do
    first = Date.beginning_of_month(today)
    blanks = List.duplicate(nil, Date.day_of_week(first) - 1)

    %{
      weeks:
        Enum.chunk_every(
          blanks ++ Enum.to_list(Date.range(first, Date.end_of_month(first))),
          7,
          7,
          List.duplicate(nil, 6)
        ),
      steps: [
        %{
          colour: @rust_600,
          title: gettext("Until the 10th day of the month"),
          text: gettext("Clear “%{section}”.", section: Queue.section_label(:month, today))
        },
        %{
          colour: @teal_300,
          title: gettext("Every few days"),
          text:
            gettext("Settle “%{today}” and “%{soon}”.",
              today: Queue.section_label(:today, today),
              soon: Queue.section_label(:soon, today)
            )
        }
      ]
    }
  end

  defp button_of(:connect_ksef), do: %{label: gettext("Connect KSeF"), url: url(~p"/ustawienia/ksef")}

  defp button_of(:connect_bank), do: %{label: gettext("Connect the account"), url: url(~p"/ustawienia/konta-bankowe")}

  defp button_of(_variant), do: %{label: gettext("Open the Inbox"), url: inbox_url()}

  defp inbox_url, do: url(~p"/skrzynka")

  defp month_name(month), do: TimeFormatter.format_date(month, "LLLL")
  defp capitalized(month), do: month |> month_name() |> String.capitalize()

  # The last day the inbox closes the previous month (`Item.closing_month/1`).
  defp closing_day(today), do: TimeFormatter.format_date(%{today | day: 10}, "d MMMM")

  defp short_date(date, today),
    do: TimeFormatter.format_date(date, if(date.year == today.year, do: "d.MM", else: "d.MM.y"))

  defp html(letter) do
    assigns =
      Map.merge(letter, %{
        css: @css,
        booking_url: @booking_url,
        signature_url: static_url("images/email/podpis-stanislaw.png"),
        signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png"),
        home_url: url(~p"/"),
        pomoc_url: url(~p"/pomoc")
      })

    ~H"""
    <.letter title={@greeting} preheader={@preheader} css={@css} lang={@lang}>
      <.paragraph>{typeset(@intro)}</.paragraph>
      <%= if @missing do %>
        <.paragraph margin_top={16}>{typeset(@missing)}</.paragraph>
        <.main_button button={@button} />
      <% end %>

      <div :if={@headline} style="padding:28px 0 0;">
        <p style={"margin:0 0 4px; font-family:#{font()}; font-size:12px; line-height:17px; font-weight:500; color:#{meta()};"}>
          {@caption}
        </p>
        <p
          class="ink"
          style={"margin:0; font-family:#{font()}; font-size:20px; line-height:26px; font-weight:500; color:#{ink()};"}
        >
          {@headline}
        </p>
      </div>
      <.panel :if={@sections != []} margin="16px 0 0">
        <%= for {section, index} <- Enum.with_index(@sections) do %>
          <p
            class="ink"
            style={"margin:#{if index == 0, do: 0, else: 20}px 0 8px; #{row_text()} font-weight:500; color:#{ink()};"}
          >
            {section.title}&nbsp;&nbsp;<span
              class="secondary"
              style={"font-weight:400; color:#{secondary()};"}
            >{section.count}</span>
          </p>
          <.rows rows={section.rows} more={section.more} />
        <% end %>
      </.panel>

      <%= if @examples != [] do %>
        <p
          class="ink"
          style={"margin:28px 0 0; #{row_text()} font-weight:500; color:#{ink()};"}
        >
          {@examples_title}
        </p>
        <.panel margin="8px 0 0"><.rows rows={@examples} /></.panel>
      <% end %>

      <.rhythm :if={@rhythm} weeks={@rhythm.weeks} steps={@rhythm.steps} />
      <.paragraph :if={@note} margin_top={28}>{typeset(@note)}</.paragraph>
      <.main_button :if={!@missing} button={@button} />

      <.divider margin="40px 0" />
      <.paragraph>
        {typeset(@booking_text)}
        <.text_link href={@booking_url}>{@booking_label}</.text_link>
      </.paragraph>

      <%!-- Spacing sits on the wrapper: Apple Mail drops margins on images. --%>
      <div style="padding:32px 0 8px; font-size:0; line-height:0;">
        <img
          class="light-only"
          src={@signature_url}
          width="115"
          height="27"
          alt="Stanisław"
          style="display:inline-block; width:115px; height:27px; border:0;"
        />
        <img
          class="dark-only"
          src={@signature_dark_url}
          width="115"
          height="27"
          alt="Stanisław"
          style="width:115px; height:27px; border:0; mso-hide:all;"
        />
      </div>
      <p
        class="ink"
        style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; font-weight:500; color:#{ink()};"}
      >
        Stanisław Madej
      </p>
      <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}>
        Firmowid ·
        <.link
          kind="unstyled"
          mailto="stanislaw@firmowid.pl"
          style={"color:#{meta()}; text-decoration:none;"}
        >stanislaw@firmowid.pl</.link>
      </p>

      <:footer>
        <.company_line home_url={@home_url} help_url={@pomoc_url} lang={@lang} />
      </:footer>
    </.letter>
    """
  end

  attr :button, :map, required: true

  defp main_button(assigns) do
    ~H"""
    <div style="padding:32px 0 0; text-align:center;">
      <.button href={@button.url} variant={:dark}>{@button.label}&nbsp;&nbsp;→</.button>
    </div>
    """
  end

  attr :margin, :string, required: true
  slot :inner_block, required: true

  # The inbox's grey page, on which its rows are white cards.
  defp panel(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style={"border-collapse:separate; margin:#{@margin};"}
    >
      <tr>
        <td
          class="panel subtle"
          bgcolor={panel_colour()}
          style={"background:#{panel_colour()}; border-radius:4px; padding:16px;"}
        >
          {render_slot(@inner_block)}
        </td>
      </tr>
    </table>
    """
  end

  attr :rows, :list, required: true
  attr :more, :string, default: nil
  attr :inner, :boolean, default: false, doc: "whether they are the rows of an opened group"

  # The rows of the inbox (`FirmowidWeb.Inbox.Components.ItemRow`).
  defp rows(assigns) do
    ~H"""
    <table
      :for={{row, index} <- Enum.with_index(@rows)}
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style={"border-collapse:separate; margin:#{if index == 0, do: 0, else: 8}px 0 0;"}
    >
      <tr>
        <td
          class="row"
          bgcolor={white()}
          style={"background:#{white()}; border-radius:4px; padding:0;"}
        >
          <table
            role="presentation"
            width="100%"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:collapse;"
          >
            <tr>
              <td
                width="30"
                valign="middle"
                style={"width:30px; padding:12px 12px 12px #{if @inner, do: 12, else: 16}px; font-size:0; line-height:0;"}
              >
                <img
                  src={static_url("images/email/inbox/#{row.tile}.png")}
                  width="30"
                  height="20"
                  alt=""
                  style="display:block; width:30px; height:20px; border:0;"
                />
              </td>
              <%!-- Takes the width the other cells leave, so that a long title is cut, not wrapped. --%>
              <td valign="middle" style="width:100%; max-width:0; padding:12px 12px 12px 0;">
                <p
                  class="secondary"
                  style={"margin:0; #{row_text()} color:#{secondary()}; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;"}
                >
                  <span class="ink" style={"font-weight:500; color:#{ink()};"}>{row.title}</span><span
                    :if={row.person}
                    class="person"
                    style="margin-left:12px;"
                  >{row.person}</span>
                </p>
                <p
                  :if={row.reason}
                  class="text"
                  style={"margin:2px 0 0; font-family:#{font()}; font-size:13px; line-height:18px; color:#{text()};"}
                >
                  {typeset(row.reason)}
                </p>
              </td>
              <td
                :if={row.amount}
                class={[if(row.income?, do: "income", else: "ink")]}
                align="right"
                valign="middle"
                style={"padding:12px 16px 12px 0; #{row_text()} font-weight:500; white-space:nowrap; color:#{if row.income?, do: income(), else: ink()};"}
              >
                {signed(row)}
              </td>
              <td
                :if={row.button}
                class="row-button"
                width="92"
                valign="middle"
                style="width:92px; padding:7px 16px 7px 0;"
              >
                <.link
                  kind="unstyled"
                  external={row.button.url}
                  target="_blank"
                  class={["ink", if(row.button.grey?, do: "subtle", else: "line")]}
                  style={"display:block; width:78px; padding:5px 6px; border:1px solid #{if row.button.grey?, do: panel_colour(), else: border()}; border-radius:4px; background:#{if row.button.grey?, do: panel_colour(), else: "transparent"}; font-family:#{font()}; font-size:14px; line-height:18px; font-weight:500; text-align:center; text-decoration:none; color:#{ink()};"}
                >
                  {row.button.label}
                </.link>
              </td>
            </tr>
          </table>
          <div
            :if={row[:rows] not in [nil, []]}
            class="opened"
            style={"background:#{opened()}; border-top:1px solid #{panel_colour()}; border-radius:0 0 4px 4px; padding:8px;"}
          >
            <.rows rows={row.rows} more={row.more} inner />
          </div>
        </td>
      </tr>
    </table>
    <p
      :if={@more}
      class="secondary"
      style={"margin:8px 0 0 #{if @inner, do: 12, else: 16}px; font-family:#{font()}; font-size:13px; line-height:18px; color:#{secondary()};"}
    >
      {@more}
    </p>
    """
  end

  attr :weeks, :list, required: true
  attr :steps, :list, required: true

  defp rhythm(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse; margin:32px 0 0;"
    >
      <tr>
        <td width="50%" valign="middle" style="width:50%; padding:0;" aria-hidden="true">
          <table
            role="presentation"
            width="100%"
            cellspacing="4"
            cellpadding="0"
            border="0"
            style="border-collapse:separate; max-width:252px;"
          >
            <tr :for={week <- @weeks}>
              <td
                :for={day <- week}
                width="14%"
                height="28"
                align="center"
                bgcolor={day_fill(day)}
                style={"height:28px; background:#{day_fill(day) || "transparent"}; border-radius:3px; font-family:#{font()}; font-size:11px; line-height:28px; color:#{day_colour(day)};"}
              >
                {if day, do: day.day, else: "\u00A0"}
              </td>
            </tr>
          </table>
        </td>
        <td
          class="section-gap"
          width="50%"
          valign="middle"
          style="width:50%; padding:0 0 0 24px;"
        >
          <div
            :for={{step, index} <- Enum.with_index(@steps)}
            style={"padding:#{if index == 0, do: 0, else: 18}px 0 0;"}
          >
            <p
              class="ink"
              style={"margin:0; font-family:#{font()}; font-size:16px; line-height:21px; font-weight:500; color:#{ink()};"}
            >
              <span style={"display:inline-block; width:9px; height:9px; background:#{step.colour}; border-radius:2px;"}></span>&nbsp;{step.title}
            </p>
            <p
              class="text"
              style={"margin:4px 0 0; font-family:#{font()}; font-size:15px; line-height:21px; color:#{text()};"}
            >
              {typeset(step.text)}
            </p>
          </div>
        </td>
      </tr>
    </table>
    """
  end

  # Working days until the 10th are for closing the month, Tuesdays and Fridays after it for
  # looking in.
  defp day_fill(nil), do: nil

  defp day_fill(day) do
    weekday = Date.day_of_week(day)

    cond do
      day.day <= 10 and LocalDate.working_day(day) == day -> @rust_600
      day.day > 10 and weekday in [2, 5] -> @teal_300
      true -> @day
    end
  end

  defp day_colour(day), do: if(day_fill(day) == @rust_600, do: @white, else: text())

  defp signed(%{income?: true, amount: amount}), do: "+" <> amount
  defp signed(%{amount: amount}), do: amount

  defp plain_text(letter) do
    [
      letter.greeting,
      letter.intro,
      letter.missing,
      letter.headline && "#{letter.caption}\n#{letter.headline}",
      Enum.map(letter.sections, &"#{&1.title} (#{&1.count})\n#{plain_rows(&1)}"),
      if(letter.examples != [],
        do: "#{letter.examples_title}\n#{plain_rows(%{rows: letter.examples, more: nil})}"
      ),
      letter.rhythm && Enum.map_join(letter.rhythm.steps, "\n", &"#{&1.title}: #{&1.text}"),
      letter.note,
      "#{letter.button.label}: #{letter.button.url}",
      "#{letter.booking_text}\n#{letter.booking_label}: #{@booking_url}",
      "Stanisław Madej\nFirmowid · stanislaw@firmowid.pl\n"
    ]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp plain_rows(%{rows: rows, more: more}) do
    rows
    |> Enum.map(fn row ->
      line =
        [row.title, row.person, row.amount && signed(row)]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join(" · ")

      inner = if row[:rows] in [nil, []], do: nil, else: plain_rows(row)

      ["- " <> line, row.reason && "  " <> row.reason, inner]
    end)
    |> List.flatten()
    |> Enum.concat([more])
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp row_text, do: "font-family:#{font()}; font-size:14px; line-height:20px;"
  defp panel_colour, do: @panel
  defp opened, do: @opened
  defp secondary, do: @secondary
  defp border, do: @border
  defp income, do: @income
end
