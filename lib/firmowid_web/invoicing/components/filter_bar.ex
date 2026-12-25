defmodule FirmowidWeb.Invoicing.Components.FilterBar do
  @moduledoc """
  Filters of the invoicing lists: the side of the invoice or the direction of the
  transaction.
  """
  use FirmowidWeb, :html

  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @doc """
  Filters of the lists of invoices and of transactions, which list every month:
  the side of the invoice or the direction of the transaction.
  """
  attr :params, :map, required: true

  attr :unmatched_count, :integer,
    default: nil,
    doc: "Unmatched entries of the list; their filter shows only above zero, or while it is open."

  def inbox_filters(assigns) do
    %{params: params, unmatched_count: unmatched_count} = assigns
    sides = side_filters(params.filter)

    # The unmatched entries get a fourth segment while there are any to match, and keep it
    # while it is open, so the list emptying by matching does not take the segment away.
    unmatched =
      if params.subfilter == :niedopasowane or (unmatched_count || 0) > 0,
        do: [{:niedopasowane, pgettext("list filter", "Unmatched"), nil, unmatched_count}],
        else: []

    segments =
      [{nil, pgettext("counterparty invoice filter", "All"), nil, nil}] ++
        Enum.map(sides, fn {key, {label, side}} -> {key, label, side, nil} end) ++ unmatched

    chosen = if Enum.any?(segments, &(elem(&1, 0) == params.subfilter)), do: params.subfilter

    assigns = assign(assigns, segments: segments, chosen: chosen)

    ~H"""
    <div class="flex shrink-0 items-center gap-4 max-md:order-last max-md:w-full">
      <.segment_bar id="side-filter" label={gettext("Filters")}>
        <:segment
          :for={{subfilter, label, side, count} <- @segments}
          patch={build_url(@params.month, @params.filter, subfilter)}
          active={@chosen == subfilter}
          phx-mounted={subfilter == :niedopasowane && segment_in()}
          phx-remove={subfilter == :niedopasowane && segment_out()}
        >
          <%!-- Each side's dot takes the colour of its side of the books. --%>
          <span
            :if={side}
            class={[
              "size-2 shrink-0 rounded-full",
              side == :income && "bg-teal-700",
              side == :expenses && "bg-rust-700"
            ]}
          ></span>
          {label}
          <span
            :if={count && count > 0}
            class="flex h-4.5 min-w-4.5 items-center justify-center rounded-full bg-grey-700 px-1.25 text-caps-sm/none font-medium text-white"
          >
            {count}
          </span>
        </:segment>
      </.segment_bar>
    </div>
    """
  end

  # The unmatched segment comes and goes with the month on screen: it folds its width and
  # fades, so the bar shrinks smoothly instead of jumping.
  # The segment's own colour transition would win over this one, so this one is important.
  @segment_fold "overflow-hidden transition-[opacity,max-width,padding,color]! duration-300 ease-in-out motion-reduce:transition-none!"

  defp segment_in, do: JS.transition({@segment_fold, "max-w-0 px-0! opacity-0", "max-w-40 opacity-100"}, time: 300)

  defp segment_out, do: JS.transition({@segment_fold, "max-w-40 opacity-100", "max-w-0 px-0! opacity-0"}, time: 300)

  defp side_filters(:invoices),
    do: [
      sprzedazowe: {pgettext("invoice side filter", "Sales"), :income},
      zakupowe: {pgettext("invoice side filter", "Purchase"), :expenses}
    ]

  defp side_filters(:transactions),
    do: [
      wplywy: {pgettext("transaction direction filter", "Incoming"), :income},
      wydatki: {pgettext("transaction direction filter", "Outgoing"), :expenses}
    ]

  defp build_url(month, filter, subfilter) do
    Navigation.invoicing_index_path(%{
      month: month,
      filter: filter,
      subfilter: subfilter
    })
  end
end
