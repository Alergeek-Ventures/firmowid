defmodule FirmowidWeb.Inbox.Components.ItemPanel do
  @moduledoc "What an item's row opens on (`ItemRow`)."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges, only: [bank_badge: 1]

  import FirmowidWeb.Inbox.Components.ItemActions,
    only: [better_file_button: 1, leave: 2, leave: 3, size_styles: 1, snooze_menu: 1]

  import FirmowidWeb.Invoicing.Components.SellerAccountWarning, only: [seller_account_warning: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Settings.Components.TaxDifferences
  alias FirmowidWeb.Settings.Utilities.TaxSettings
  alias FirmowidWeb.Terms.Components.Amendment

  @doc """
  What stands behind the item: its facts, the invoice beside them and the other things to do
  with it, putting it aside last.
  """
  attr :item, :map, required: true
  attr :today, Date, required: true

  attr :upload, :map,
    default: nil,
    doc:
      "adds the invoice of the item's transfer: the selector of the page's file `input`, whether the transfer's file is still sent or read (`reading?`) and whether another transfer's file is being sent (`disabled?`)"

  attr :layer, :atom, default: :me, values: [:company, :me], doc: "see `ItemRow.item_row/1`"
  attr :nested?, :boolean, default: false, doc: "whether its row is one of a group"

  def item_panel(assigns) do
    {connect, others} =
      assigns.item
      |> Map.get(:decisions, [])
      |> Enum.reject(& &1.primary?)
      |> Enum.split_with(&(&1.action == :confirm_match))

    assigns =
      assign(assigns,
        company?: assigns.layer == :company,
        narrow_sheet?: assigns.layer == :company and assigns.item[:reminder] != nil,
        facts: concerned(assigns.item) ++ Map.get(assigns.item, :facts, []),
        connect: connect,
        others: others
      )

    # What cannot be put aside may leave nothing else to do here.
    assigns =
      assign(
        assigns,
        :actions?,
        assigns.others != [] or assigns.upload != nil or !assigns.item[:permanent?] or
          Enum.any?(
            [:page, :not_this, :terms_amendment, :reminder],
            &Map.has_key?(assigns.item, &1)
          )
      )

    ~H"""
    <div id={"item-#{@item.id}-panel"} class={panel_styles()}>
      <div class="overflow-hidden">
        <%!-- Under the row, inset from the frame; in a group, as long as the lines between rows. --%>
        <div :if={@company?} class={["h-px bg-grey-200", !@nested? && "mx-2"]}></div>
        <div class={
          [
            "grid items-start gap-6 rounded-b-sm py-4 pr-4 pl-14.5 @max-[27.5rem]:pl-4",
            !@company? && "border-t border-grey-100 bg-grey-50",
            Map.has_key?(@item, :invoice) && !@narrow_sheet? &&
              "@min-[42.5rem]:grid-cols-[minmax(0,1fr)_21rem]",
            # A narrower sheet leaves the reminder, "Pomiń" and "Odłóż" one line.
            Map.has_key?(@item, :invoice) && @narrow_sheet? &&
              "@min-[42.5rem]:grid-cols-[minmax(0,1fr)_19rem] @min-[42.5rem]:gap-x-3"
          ]
        }>
          <div class="flex min-w-0 flex-col gap-4">
            <.seller_account_warning
              :if={@item[:account_warning]}
              id={"item-#{@item.id}-account-warning"}
              {@item.account_warning}
            />
            <.invoice_series :if={@item[:series]} series={@item.series} />
            <dl :if={@facts != []} class="flex flex-col gap-2">
              <.fact
                :for={{fact, index} <- Enum.with_index(@facts)}
                id={"item-#{@item.id}-fact-#{index}"}
                fact={fact}
              />
            </dl>
            <p
              :if={@item.context && (@facts == [] or @item.person)}
              class="max-w-prose text-sm text-grey-900"
            >
              <%= if Map.get(@item, :differences, []) == [] do %>
                {@item.context}
              <% else %>
                <TaxDifferences.list
                  differences={@item.differences}
                  lead={TaxSettings.inbox_lead()}
                />
              <% end %>
            </p>
            <Amendment.document_links :if={Map.has_key?(@item, :terms_amendment)} class="text-sm" />
            <%!-- What to do without an invoice no longer concerns a transfer with one to connect. --%>
            <p :if={@item[:note] && @connect == []} class="max-w-prose text-sm role-secondary">
              {@item.note}
            </p>
            <p :if={@item[:reminder]} class="max-w-prose text-sm role-secondary">
              {gettext(
                "You copy a ready message with the amount and invoice link. Firmowid will not send it for you."
              )}
            </p>
            <div
              :if={@actions?}
              class={
                [
                  "flex flex-wrap items-center gap-2",
                  # Wrapped lines keep their 44px tap areas apart.
                  @company? && "max-md:gap-y-3.5 max-md:@max-[27.5rem]:gap-y-2"
                ]
              }
            >
              <.reminder_button :if={@item[:reminder]} item={@item} layer={@layer} />
              <%!-- The owner's decision on new legal texts is posted, so its record gets the address. --%>
              <Amendment.decision_form
                :if={Map.has_key?(@item, :terms_amendment)}
                id={"item-#{@item.id}-decision"}
                choices={@item.terms_amendment}
                button_class={size_styles(@layer)}
              />
              <.button
                :for={decision <- @connect}
                id={"item-#{@item.id}-#{decision.action}"}
                type="button"
                size="small"
                variant="tertiary"
                class={size_styles(@layer)}
                phx-click={leave(@item.id, "decide_item", %{decision: decision.action})}
              >
                {decision.label}
              </.button>
              <.invoice_upload
                :if={@upload}
                layer={@layer}
                id={"item-#{@item.id}-upload"}
                transaction_id={@item.invoice_for}
                upload={@upload}
                variant={if @item[:invoice], do: "outline", else: "tertiary"}
              />
              <.button
                :if={@item[:not_this]}
                id={"item-#{@item.id}-not-this"}
                type="button"
                size="small"
                variant="outline"
                class={[size_styles(@layer), @item[:reminder] && half_styles(@layer)]}
                phx-click={leave(@item.id, "snooze_item")}
              >
                {@item.not_this}
              </.button>
              <.link
                :if={@item[:page]}
                kind="button"
                navigate={@item.page.href}
                size="small"
                variant="outline"
                class={size_styles(@layer)}
              >
                {@item.page.label}
              </.link>
              <%!-- In the row unless a decision takes its place. --%>
              <.better_file_button
                :if={Map.has_key?(@item, :better_file_for) and Queue.primary_decision(@item) != nil}
                layer={@layer}
                item={@item}
                variant="outline"
              />
              <.button
                :for={decision <- @others}
                id={"item-#{@item.id}-#{decision.action}"}
                type="button"
                size="small"
                variant="outline"
                class={[size_styles(@layer), @item[:reminder] && half_styles(@layer)]}
                phx-click={leave(@item.id, "decide_item", %{decision: decision.action})}
              >
                {decision.label}
              </.button>
              <.snooze_menu
                :if={!@item[:permanent?]}
                item={@item}
                today={@today}
                phone_class={[@item[:reminder] && half_styles(@layer)]}
                layer={@layer}
              />
            </div>
          </div>
          <.invoice_sheet :if={@item[:invoice]} invoice={@item.invoice} narrow?={@narrow_sheet?} />
        </div>
      </div>
    </div>
    """
  end

  attr :item, :map, required: true
  attr :layer, :atom, required: true

  # Copies a message for the client to send on one's own; the item stays.
  defp reminder_button(assigns) do
    ~H"""
    <.button
      id={"item-#{@item.id}-reminder"}
      type="button"
      size="small"
      variant="tertiary"
      class={[wrap_styles(@layer), size_styles(@layer)]}
      aria-describedby={"item-#{@item.id}-toggle"}
      phx-hook="CopyToClipboard"
      data-copy-event="copy_reminder"
      data-copy-id={@item.id}
    >
      <.figma_icon name="copy" class="size-4" />
      <span data-copy-label>{gettext("Copy reminder for the client")}</span>
      <%!-- As wide as the label it replaces, so the buttons beside it stay in place. --%>
      <span data-copy-done class="relative hidden">
        <span class="invisible">{gettext("Copy reminder for the client")}</span>
        <span class="absolute inset-0 flex items-center justify-center">{gettext("Copied")}</span>
      </span>
    </.button>
    """
  end

  # On the narrowest phones the label takes two lines.
  defp wrap_styles(:me), do: "max-md:h-auto! max-md:min-h-12 max-md:w-full max-md:px-1! max-md:whitespace-normal"

  defp wrap_styles(:company),
    do:
      "max-md:@max-[27.5rem]:h-auto! max-md:@max-[27.5rem]:min-h-12 max-md:@max-[27.5rem]:w-full max-md:@max-[27.5rem]:px-1! max-md:@max-[27.5rem]:whitespace-normal"

  # Beside the reminder, the two other ways out share a line in halves.
  defp half_styles(:me), do: "max-md:flex-1"
  defp half_styles(:company), do: "max-md:@max-[27.5rem]:flex-1"

  # The row may cut the name short.
  defp concerned(%{category: :team, person: person, facts: _facts}) when is_binary(person),
    do: [%{label: gettext("Person"), value: person}]

  defp concerned(_item), do: []

  attr :id, :string, required: true
  attr :transaction_id, :string, required: true
  attr :upload, :map, required: true
  attr :variant, :string, required: true
  attr :layer, :atom, required: true

  defp invoice_upload(assigns) do
    ~H"""
    <.button
      :if={!@upload.reading?}
      id={@id}
      type="button"
      size="small"
      variant={@variant}
      class={size_styles(@layer)}
      disabled={@upload.disabled?}
      phx-click={
        "choose_invoice"
        |> JS.push(value: %{transaction_id: @transaction_id})
        |> JS.dispatch("click", to: @upload.input)
      }
    >
      {gettext("Add invoice")}
    </.button>
    <p
      :if={@upload.reading?}
      role="status"
      class="flex h-7.5 items-center gap-1.5 pr-1.75 text-sm role-secondary max-md:h-12"
    >
      <Lucideicons.loader_circle class="size-4 motion-safe:animate-spin" aria-hidden="true" />
      {gettext("Reading the file…")}
    </p>
    """
  end

  attr :id, :string, required: true
  attr :fact, :map, required: true

  defp fact(assigns) do
    ~H"""
    <div class="grid grid-cols-[7rem_minmax(0,1fr)] gap-x-3 text-sm">
      <dt class="role-secondary">{@fact.label}</dt>
      <dd class="flex min-w-0 items-start gap-2 text-grey-900">
        <span :if={@fact[:bank]} class="relative h-5 w-7.5 shrink-0" aria-hidden="true">
          <.bank_badge institution={@fact.bank} size="mini" class="origin-top-left scale-[0.8333]" />
        </span>
        <span class="min-w-0 wrap-anywhere">{@fact.value}</span>
        <.button
          :if={@fact[:copy]}
          id={@id}
          phx-hook="CopyToClipboard"
          data-copy-text={@fact.copy}
          type="button"
          variant="unstyled"
          aria-label={gettext("Copy %{field}", field: @fact.label)}
          class="relative flex size-5 shrink-0 cursor-pointer items-center justify-center rounded-xs text-grey-600 before:absolute before:-inset-1 hover:text-grey-900 max-md:before:-inset-3"
        >
          <span data-copy-label><.figma_icon name="copy" class="size-4" /></span>
          <span data-copy-done class="hidden"><.figma_icon name="check" class="size-4" /></span>
        </.button>
      </dd>
    </div>
    """
  end

  attr :series, :map, required: true

  # The invoices the rhythm was read from, beside the forecasts it gives.
  defp invoice_series(assigns) do
    ~H"""
    <div class="grid gap-x-12 gap-y-4 text-sm @min-[42.5rem]:grid-cols-2">
      <div class="flex flex-col gap-2">
        <h4 class="font-medium text-grey-900">{pgettext("invoices", "Issued")}</h4>
        <ul class="flex flex-col gap-2">
          <li
            :for={invoice <- @series.issued}
            class="grid grid-cols-[7rem_minmax(0,1fr)_auto] gap-x-3 text-grey-900"
          >
            <span>{invoice.date}</span>
            <span class="truncate role-secondary">{invoice.number}</span>
            <span class="tabular-nums">{invoice.amount}</span>
          </li>
        </ul>
      </div>
      <div class="flex flex-col gap-2">
        <h4 class="font-medium text-grey-900">{gettext("Forecasts to add")}</h4>
        <ul class="flex flex-col gap-2">
          <li :for={forecast <- @series.planned} class="flex justify-between gap-3 text-grey-900">
            <span>{forecast.date}</span>
            <span class="tabular-nums">{forecast.amount}</span>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  attr :invoice, :map, required: true
  attr :narrow?, :boolean, default: false

  # The invoice in short, as on paper; a check marks what agrees with the transfer beside it.
  defp invoice_sheet(assigns) do
    ~H"""
    <div class={[
      "flex min-w-0 flex-col gap-4 rounded-sm border border-grey-200 bg-white text-xs text-grey-900",
      if(@narrow?, do: "p-3", else: "p-4")
    ]}>
      <div class="flex items-baseline justify-between gap-3">
        <p class="flex min-w-0 items-center gap-1 text-sm font-semibold wrap-anywhere">
          {gettext("Invoice %{number}", number: @invoice.number)}
          <.agrees :if={:number in @invoice.matching} />
        </p>
        <p :if={@invoice.issued_on} class="shrink-0 text-grey-600">
          {TimeFormatter.format_date(@invoice.issued_on)}
        </p>
      </div>
      <div :if={@invoice.party} class="flex flex-col gap-0.5">
        <p class="text-grey-600">
          {if @invoice.side == :sales, do: gettext("Buyer"), else: gettext("Seller")}
        </p>
        <p class="flex items-center gap-1 wrap-anywhere">
          {@invoice.party}<.agrees :if={:party in @invoice.matching} />
        </p>
      </div>
      <ul :if={@invoice.lines != []} class="flex flex-col gap-1 border-t border-grey-200 pt-3">
        <li :for={line <- @invoice.lines} class="truncate">{line}</li>
      </ul>
      <div class="flex items-center justify-between gap-3 border-t border-grey-200 pt-3 text-sm font-semibold">
        <p>{if @invoice[:refund?], do: gettext("Total to refund"), else: gettext("Total due")}</p>
        <p class="flex items-center gap-1 tabular-nums">
          {@invoice.total}<.agrees :if={:total in @invoice.matching} />
        </p>
      </div>
      <div class={["flex items-center justify-between", if(@narrow?, do: "gap-2", else: "gap-3")]}>
        <p class="text-grey-600">
          <%= if @invoice.due_on && !@invoice[:refund?] do %>
            {gettext("Payment due: %{date}", date: TimeFormatter.format_date(@invoice.due_on))}
          <% end %>
        </p>
        <.link kind="text" size="small" navigate={@invoice.href} class="shrink-0">{gettext(
          "Open the invoice"
        )}</.link>
      </div>
    </div>
    """
  end

  defp agrees(assigns) do
    ~H"""
    <span class="shrink-0 text-moss-700">
      <Lucideicons.check class="size-4" aria-hidden="true" />
      <span class="sr-only">{gettext("agrees with the transfer")}</span>
    </span>
    """
  end

  @doc "Unfolds a panel from no height where its row opened."
  @spec panel_styles() :: String.t()
  def panel_styles,
    do:
      "grid grid-rows-[1fr] transition-[grid-template-rows,opacity] duration-200 ease-out motion-reduce:transition-none starting:grid-rows-[0fr] starting:opacity-0"
end
