defmodule FirmowidWeb.Invoicing.Components.CounterpartyList do
  @moduledoc """
  The list of counterparties, the same wherever they are listed: the page of counterparties,
  which opens one, and the sales invoice wizard, which picks one.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias Phoenix.LiveView.Rendered

  attr :id, :string, required: true

  attr :counterparties, :list,
    required: true,
    doc: "the counterparties, each with its `display_label` loaded"

  attr :navigate, :any,
    default: nil,
    doc: "for rows that open a page: a function from the counterparty to its path"

  attr :pick, :any,
    default: nil,
    doc: "for rows that send an event: a function from the counterparty to the `phx-*` attributes"

  attr :archived?, :boolean, default: false, doc: "greys the rows out"

  attr :sticky?, :boolean,
    default: false,
    doc: "keeps the heading under the page's sticky toolbar"

  attr :class, :any, default: nil

  slot :col,
    doc: "a column after the identifier, hidden on phones; its content gets the counterparty" do
    attr :label, :string
    attr :width, :string, required: true, doc: "the column's track in the grid"
    attr :class, :any, doc: "for the heading and the cells"
  end

  slot :empty, required: true, doc: "in place of the rows when there are none"

  # Figma "Wiersz kontrahenta": the counterparty fills the row and the identifier takes
  # 200px, 24px apart. On phones the identifier goes under the name.
  # TODO(design-review): provisional: the wizard's list has no country column, so that both
  # lists are the same. Alternative: bring it back there through the `col` slot.
  @spec counterparty_list(map()) :: Rendered.t()
  def counterparty_list(assigns) do
    columns =
      Enum.join(
        ["minmax(0,1fr)", "12.5rem"] ++ Enum.map(assigns.col, & &1.width) ++ ["min-content"],
        " "
      )

    assigns = assign(assigns, :columns, columns)

    ~H"""
    <div
      id={@id}
      style={"--columns: #{@columns}"}
      class={[
        "grid content-start gap-x-6 gap-y-2 max-md:grid-cols-[minmax(0,1fr)_min-content] md:grid-cols-(--columns)",
        @class
      ]}
    >
      <div
        id={"#{@id}-header"}
        class={
          [
            "col-span-full grid grid-cols-subgrid px-4 py-1 text-sm/[1.35] text-grey-600 not-in-data-invoice-screen:role-table-header",
            @sticky? &&
              "sticky top-21 z-1 bg-grey-100 transition-[padding,border-width,border-color] duration-75 max-md:static",
            # An empty list keeps the heading's room, so the empty state stays in place.
            @counterparties == [] && "invisible"
          ]
        }
        phx-hook={@sticky? && "ScrollStyle"}
        data-classes={@sticky? && "border-b-4 border-solid border-grey-700/40 pt-3"}
        data-scroll-offset={@sticky? && "90"}
      >
        <p>{gettext("Counterparty")}</p>
        <p class="text-right max-md:hidden">{gettext("Identifier")}</p>
        <p :for={col <- @col} class={col_styles(col)}>
          {col[:label]}
        </p>
        <span />
      </div>

      <div :if={@counterparties == []} class="col-span-full">{render_slot(@empty)}</div>

      <%!-- The name is the row's link or button, and its `after` stretches it over the row. --%>
      <div
        :for={{counterparty, index} <- Enum.with_index(@counterparties)}
        :key={counterparty.id}
        style={"--row: #{min(index, 12)}"}
        class={[
          "group relative col-span-full grid grid-cols-subgrid items-center rounded-sm bg-white px-4 has-[.phx-click-loading]:opacity-70 max-md:py-3 md:h-[57px]",
          if(@archived?, do: "text-grey-600", else: "text-grey-900")
        ]}
      >
        <div class="flex min-w-0 items-center gap-4">
          <.counterparty_icon counterparty={counterparty} archived?={@archived?} />
          <div class="min-w-0">
            <.link
              :if={@navigate}
              kind="unstyled"
              navigate={@navigate.(counterparty)}
              class={name_styles()}
              title={counterparty.display_label}
            >
              <span class="block truncate">{counterparty.display_label}</span>
            </.link>
            <.button
              :if={@pick}
              type="button"
              variant="unstyled"
              class={name_styles()}
              title={counterparty.display_label}
              {@pick.(counterparty)}
            >
              <span class="block truncate">{counterparty.display_label}</span>
            </.button>
            <p
              :if={CounterpartyHelpers.identifier(counterparty) != "—"}
              class={[
                "truncate text-sm/[1.35] not-in-data-invoice-screen:role-body md:hidden",
                if(@archived?, do: "text-grey-600", else: "text-grey-700")
              ]}
            >
              {CounterpartyHelpers.identifier(counterparty)}
            </p>
          </div>
        </div>

        <p class={[
          "truncate text-right text-base/[1.35] not-in-data-invoice-screen:role-body max-md:hidden",
          identifier_styles(counterparty, @archived?)
        ]}>
          {CounterpartyHelpers.identifier(counterparty)}
        </p>

        <div
          :for={col <- @col}
          class={["text-base/[1.35] not-in-data-invoice-screen:role-body", col_styles(col)]}
        >
          {render_slot(col, counterparty)}
        </div>

        <Lucideicons.chevron_right class="size-4 shrink-0 text-black" aria-hidden="true" />
      </div>
    </div>
    """
  end

  defp name_styles do
    "block max-w-full cursor-pointer text-left text-base/[1.35] not-in-data-invoice-screen:role-card-title group-hover:underline after:absolute after:inset-0 after:rounded-sm after:content-[''] focus-visible:outline-none focus-visible:after:outline-2 focus-visible:after:outline-grey-900"
  end

  defp col_styles(col), do: ["text-right text-nowrap max-md:hidden", col[:class]]

  # A missing identifier ("—") is lighter than one in place (Figma "Wiersz kontrahenta").
  defp identifier_styles(counterparty, archived?) do
    cond do
      CounterpartyHelpers.identifier(counterparty) == "—" -> "text-grey-400"
      archived? -> "text-grey-600"
      true -> "text-grey-700"
    end
  end

  attr :counterparty, :map, required: true
  attr :archived?, :boolean, required: true

  # Figma "Icons" Company / User: Lucide building-2 and user, black, grey once archived.
  # The website icon fades in over the type icon once loaded; one that fails stays
  # hidden (the `data-progressive` script in the root layout). Its white background
  # covers the type icon behind a transparent logo, on the white row. Only companies
  # get a website domain (`CounterpartyWebsiteWorker`).
  defp counterparty_icon(assigns) do
    ~H"""
    <span class="relative flex size-6 shrink-0">
      <Lucideicons.render!
        name={if(@counterparty.type == :company, do: "building-2", else: "user")}
        class={["size-6", if(@archived?, do: "text-grey-500", else: "text-black")]}
        aria-hidden="true"
      />
      <img
        :if={@counterparty.website_domain}
        data-progressive
        src={~p"/logotypy/#{@counterparty.website_domain}"}
        alt=""
        loading="lazy"
        decoding="async"
        class="absolute inset-0 size-full bg-white object-contain"
      />
    </span>
    """
  end
end
