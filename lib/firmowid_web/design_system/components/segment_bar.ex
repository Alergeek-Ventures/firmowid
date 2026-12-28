defmodule FirmowidWeb.DesignSystem.Components.SegmentBar do
  @moduledoc """
  The switch between the few views or filters of one list, as on the lists of invoices and
  transactions: a bordered bar whose grey highlight slides under the chosen segment.
  """

  use FirmowidUI, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias FirmowidUI.Components.Button
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the bar. Exactly one segment is `active`. A segment is a link when the choice lives
  in the URL (`patch`), else a button with `phx-click`. On phones the bar fills its row, and
  with `fill` everywhere, in equal segments.
  """
  @spec segment_bar(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :label, :string, required: true, doc: "Accessible name of the bar."
  attr :fill, :boolean, default: false, doc: "fills the row at every width, not only on phones"

  slot :segment, required: true do
    attr :patch, :string
    attr :active, :boolean
    attr :count, :integer, doc: "how many records it holds; left out when nil"
    attr :"phx-click", :any
    attr :"phx-mounted", :any
    attr :"phx-remove", :any
  end

  def segment_bar(assigns) do
    ~H"""
    <%!-- The hook moves the highlight at the click, before the list changes; until the hook
         places it, the chosen segment is highlighted itself. --%>
    <div
      id={@id}
      phx-hook=".SegmentBar"
      role={if Enum.any?(@segment, & &1[:patch]), do: "navigation", else: "group"}
      aria-label={@label}
      class={[
        "relative flex h-9 scrollbar-none items-center gap-0.5 overflow-x-auto overflow-y-hidden rounded-md border border-grey-200 max-md:w-full",
        @fill && "w-full"
      ]}
    >
      <span
        id={"#{@id}-highlight"}
        phx-update="ignore"
        data-highlight
        aria-hidden="true"
        class="absolute inset-y-0 left-0 hidden rounded-[2px] bg-grey-200 duration-300 ease-out data-ready:block motion-safe:transition-[translate,width]"
      />
      <%= for segment <- @segment do %>
        <.link
          :if={segment[:patch]}
          kind="unstyled"
          patch={segment.patch}
          data-segment
          data-active={segment[:active]}
          phx-mounted={segment[:"phx-mounted"]}
          phx-remove={segment[:"phx-remove"]}
          aria-current={segment[:active] && "page"}
          class={[segment_styles(), @fill && "flex-1"]}
        >
          {render_slot(segment)}
          <.segment_count count={segment[:count]} active={segment[:active]} />
        </.link>
        <Button.button
          :if={!segment[:patch]}
          type="button"
          variant="unstyled"
          data-segment
          data-active={segment[:active]}
          phx-click={segment[:"phx-click"]}
          phx-mounted={segment[:"phx-mounted"]}
          phx-remove={segment[:"phx-remove"]}
          aria-pressed={to_string(segment[:active] == true)}
          class={["cursor-pointer", segment_styles(), @fill && "flex-1"]}
        >
          {render_slot(segment)}
          <.segment_count count={segment[:count]} active={segment[:active]} />
        </Button.button>
      <% end %>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".SegmentBar">
        export default {
          mounted() {
            this.highlight = this.el.querySelector("[data-highlight]");
            // Clicked, the highlight moves at once; the list follows when the server answers.
            this.el.addEventListener("click", event => {
              const segment = event.target.closest("[data-segment]");
              if (segment) this.place(segment, true);
            });
            // Fonts loading or the bar resizing move the segments, and the highlight with them.
            this.observer = new ResizeObserver(() => this.place(this.active(), false));
            this.observer.observe(this.el);
            this.place(this.active(), false);
          },
          updated() {
            this.place(this.active(), true);
          },
          destroyed() {
            this.observer.disconnect();
          },
          active() {
            return this.el.querySelector("[data-segment][data-active]");
          },
          place(segment, animate) {
            if (!segment) return;
            const highlight = this.highlight;
            if (!animate) highlight.style.transition = "none";
            highlight.style.width = `${segment.offsetWidth}px`;
            highlight.style.translate = `${segment.offsetLeft}px`;
            highlight.dataset.ready = "";
            // Where the segments do not fit, the bar scrolls sideways to the chosen one.
            const start = segment.offsetLeft;
            const end = start + segment.offsetWidth - this.el.clientWidth;
            if (this.el.scrollLeft > start) this.el.scrollLeft = start;
            else if (this.el.scrollLeft < end) this.el.scrollLeft = end;
            if (!animate) {
              highlight.offsetWidth;
              highlight.style.transition = "";
            }
          }
        }
      </script>
    </div>
    """
  end

  @doc """
  Renders the bar whose segments are chosen independently: any number at once, a second click lets
  one go, and none chosen means everything. So nothing slides, and a chosen one carries an X.
  Segments that do not fit scroll sideways.
  """
  @spec toggle_bar(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :label, :string, required: true, doc: "Accessible name of the bar."

  slot :toggle, required: true do
    attr :chosen, :boolean
    attr :count, :integer, doc: "how many records it holds; left out when nil"
    attr :"phx-click", :any
  end

  def toggle_bar(assigns) do
    ~H"""
    <div
      id={@id}
      role="group"
      aria-label={@label}
      class="flex h-9 shrink-0 scrollbar-none items-stretch gap-0.5 overflow-x-auto rounded-md border border-grey-200 max-md:h-12"
    >
      <Button.button
        :for={toggle <- @toggle}
        type="button"
        variant="unstyled"
        aria-pressed={to_string(toggle[:chosen] == true)}
        phx-click={toggle[:"phx-click"]}
        class={[
          "flex flex-1 cursor-pointer items-center justify-center gap-1.5 rounded-[2px] px-3 text-sm font-medium whitespace-nowrap transition-colors focus-visible:-outline-offset-2",
          if(toggle[:chosen],
            do: "bg-grey-200 text-grey-900 hover:bg-grey-300",
            else: "text-grey-700 hover:bg-grey-200"
          )
        ]}
      >
        {render_slot(toggle)}
        <.segment_count count={toggle[:count]} active={toggle[:chosen]} />
        <Lucideicons.x :if={toggle[:chosen]} class="size-4" aria-hidden="true" />
      </Button.button>
    </div>
    """
  end

  attr :count, :integer, required: true
  attr :active, :boolean, required: true

  defp segment_count(assigns) do
    ~H"""
    <span :if={@count} class={["tabular-nums", !@active && "text-grey-600"]}>{@count}</span>
    """
  end

  # The hook's highlight takes over from the chosen segment's own. The bar clips what leaves it,
  # so the focus outline sits inside the segment.
  defp segment_styles,
    do:
      "relative flex h-full items-center justify-center gap-1.5 rounded-[2px] px-3 text-sm font-medium whitespace-nowrap text-grey-700 transition-colors hover:text-grey-900 focus-visible:-outline-offset-2 data-active:bg-grey-200 data-active:text-grey-900 max-md:flex-1 [:has(>[data-highlight][data-ready])>&]:bg-transparent!"
end
