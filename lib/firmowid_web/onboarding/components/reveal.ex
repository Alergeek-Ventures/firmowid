defmodule FirmowidWeb.Onboarding.Components.Reveal do
  @moduledoc """
  A block of a sign-up form that opens in place when it appears and closes when it goes (a notice,
  the fields to fill by hand): its height grows from nothing together with a fade, so what stands
  below slides instead of jumping. Pure CSS (a transition of `grid-template-rows` from `0fr` to `1fr`, from the
  block's `starting` style, which only a block that arrives has: one drawn first or patched later does not start
  again) and, for the closing, `phx-remove`. The gap above the block is inside it, so it opens with it. With reduced
  motion only the fade is left.

  The old first steps have no such animation (their banners only drop in); this is a proposal for the
  new flow.
  """
  use FirmowidWeb, :html

  alias Phoenix.LiveView.JS
  alias Phoenix.LiveView.Rendered

  @doc "Renders the block; `animate` is off for what the page was first drawn with."
  @spec reveal(map()) :: Rendered.t()
  attr :id, :string,
    required: true,
    doc: "a block of another content has another id, so it is replaced, not patched"

  attr :animate, :boolean, default: true
  attr :gap, :boolean, default: true, doc: "whether a gap of the form stands above the block"
  attr :rest, :global, include: ~w(phx-mounted)
  slot :inner_block, required: true

  def reveal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-hook=".RevealIn"
      data-animate={to_string(@animate)}
      class="grid grid-rows-[1fr]"
      phx-remove={
        @animate &&
          JS.transition(
            {"transition-[grid-template-rows,opacity] duration-200 ease-out motion-reduce:transition-opacity",
             "grid-rows-[1fr] opacity-100", "grid-rows-[0fr] opacity-0"},
            time: 200
          )
      }
      {@rest}
    >
      <%!-- Room around the content, so that the focus ring of a field is not clipped by the closing. --%>
      <div class="-mx-1 -mb-1 min-h-0 overflow-hidden px-1 pb-1">
        <div class={[@gap && "pt-4"]}>{render_slot(@inner_block)}</div>
      </div>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".RevealIn">
      // A block opens when it arrives after the page was drawn: its height grows from nothing together
      // with a fade, so what stands below slides. It is a player of its own, started in the patch that
      // brings the block, so nothing is drawn full-size before it and nothing already on the page starts
      // again. What the first drawing brings stays as it is.
      let live = false;
      export default {
        mounted() {
          if (!live) {
            setTimeout(() => (live = true), 100);
            return;
          }
          if (this.el.dataset.animate !== "true") return;
          const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          this.el.animate(
            reduced
              ? [{ opacity: 0 }, { opacity: 1 }]
              : [
                  { gridTemplateRows: "0fr", opacity: 0 },
                  { gridTemplateRows: "1fr", opacity: 1 },
                ],
            { duration: 240, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
          );
        },
      };
    </script>
    """
  end
end
