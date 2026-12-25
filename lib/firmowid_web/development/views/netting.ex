defmodule FirmowidWeb.Development.Views.Netting do
  @moduledoc """
  Development-only demo of `Firmowid.Invoicing.Netting`: a made-up network of firms and what
  is left of its debts once the circular ones are cancelled. The sample comes from a fixed
  seed, so every load shows the same numbers. The share that disappears depends on how the
  sample is drawn and says nothing about real firms.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Analysis.Utilities.Amounts, only: [ratio: 2, whole_money: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.Netting

  @guide_path "/development"

  @seed 1
  @firms Enum.to_list(1..30)
  # The last five firms have no receivables, so no circle can pass through them.
  @creditors Enum.to_list(1..25)
  # A few large debtors, as in a real supply chain, take a part of all debts.
  @large_debtors Enum.to_list(1..4)
  @large_debtor_share 0.4
  @debts 60
  @amounts Enum.to_list(1_000..20_000)

  @center 400
  @radius 330
  @label_radius 342

  @impl true
  def mount(_params, _session, socket) do
    sample = sample()
    %{cycles: cycles, debts: remaining} = Netting.cancel(sample)

    before =
      Enum.reduce(sample, %{}, fn {d, c, amount}, all ->
        Map.update(all, {d, c}, amount, &(&1 + amount))
      end)

    total = before |> Map.values() |> Enum.sum()
    removed = total - (remaining |> Map.values() |> Enum.sum())

    {:ok,
     assign(socket,
       page_title: "Kompensata",
       guide_path: @guide_path,
       center: @center,
       radius: @radius,
       label_radius: @label_radius,
       firms: @firms,
       cycles: cycles,
       total: total,
       removed: removed,
       # Untouched debts first, so the changed ones are drawn over them.
       arrows: before |> Enum.map(&arrow(&1, remaining)) |> Enum.sort_by(&(&1.state != :unchanged))
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-4xl flex-col gap-10 p-8">
      <header class="flex flex-col gap-2">
        <.link navigate={@guide_path} kind="text" class="self-start">← Development</.link>
        <h1 class="text-2xl font-medium">Kompensata</h1>
        <p class="text-sm text-grey-700">Dane zmyślone. Wynik pokazuje mechanizm, nie rynek.</p>
      </header>

      <section class="flex flex-col gap-1">
        <p id="netting-result" class="text-xl font-semibold tabular-nums">
          Zniknęło {ratio(Decimal.new(@removed), Decimal.new(@total))} długu: {whole_money(@removed)} z {whole_money(
            @total
          )}
        </p>
        <p class="text-sm text-grey-700">Saldo każdej firmy zostaje bez zmian.</p>
      </section>

      <figure id="netting-graph" class="flex flex-col gap-4 rounded-sm bg-white p-4">
        <svg viewBox="0 0 800 800" role="img" aria-label="Kompensata" class="w-full">
          <defs>
            <marker
              :for={state <- [:unchanged, :reduced, :gone]}
              id={"netting-arrow-#{state}"}
              viewBox="0 0 10 10"
              refX="16"
              refY="5"
              markerWidth="7"
              markerHeight="7"
              orient="auto"
            >
              <path
                d="M0 0 10 5 0 10z"
                class={[if(state == :unchanged, do: "fill-grey-400", else: "fill-black")]}
              />
            </marker>
          </defs>
          <path
            :for={arrow <- @arrows}
            d={arrow.path}
            class={["fill-none", line_styles(arrow.state)]}
            marker-end={"url(#netting-arrow-#{arrow.state})"}
          />
          <g :for={firm <- @firms}>
            <circle cx={x(firm, @radius)} cy={y(firm, @radius)} r="4" class="fill-black" />
            <text
              x={x(firm, @label_radius)}
              y={y(firm, @label_radius)}
              text-anchor={if(x(firm, @label_radius) < @center, do: "end", else: "start")}
              dominant-baseline="middle"
              class="fill-grey-900 text-xs"
            >
              Firma {firm}
            </text>
          </g>
        </svg>
        <figcaption class="flex flex-wrap gap-6 text-sm text-grey-700">
          <span
            :for={{state, label} <- [unchanged: "bez zmian", reduced: "zmniejszony", gone: "zniknął"]}
            class="flex items-center gap-2"
          >
            <svg viewBox="0 0 32 8" class="h-2 w-8" aria-hidden="true">
              <path d="M0 4H32" class={line_styles(state)} />
            </svg>
            {label}
          </span>
        </figcaption>
      </figure>

      <section class="flex flex-col gap-3">
        <h2 class="text-lg font-medium">Skreślone cykle</h2>
        <ol id="netting-cycles" class="flex flex-col gap-2 text-sm">
          <li :for={cycle <- @cycles} class="flex justify-between gap-4 border-b border-grey-200 pb-2">
            <span>{Enum.map_join(cycle.path, " → ", &"Firma #{&1}")}</span>
            <span class="text-nowrap tabular-nums">{whole_money(cycle.amount)}</span>
          </li>
        </ol>
      </section>
    </div>
    """
  end

  defp sample do
    {debts, _random} =
      Enum.map_reduce(1..@debts, :rand.seed_s(:exsss, @seed), fn _index, random ->
        debt(random)
      end)

    debts
  end

  defp debt(random) do
    {creditor, random} = pick(@creditors, random)
    {roll, random} = :rand.uniform_s(random)
    debtors = if roll < @large_debtor_share, do: @large_debtors, else: @firms
    {debtor, random} = pick(List.delete(debtors, creditor), random)
    {amount, random} = pick(@amounts, random)
    {{debtor, creditor, amount}, random}
  end

  defp pick(options, random) do
    {position, random} = :rand.uniform_s(length(options), random)
    {Enum.at(options, position - 1), random}
  end

  defp arrow({{debtor, creditor} = pair, amount}, remaining) do
    state =
      case remaining do
        %{^pair => ^amount} -> :unchanged
        %{^pair => _less} -> :reduced
        _ -> :gone
      end

    %{state: state, path: curve(debtor, creditor)}
  end

  # Bent to one side, so two firms that owe each other get two separate arrows.
  defp curve(from, to) do
    {x1, y1, x2, y2} = {x(from, @radius), y(from, @radius), x(to, @radius), y(to, @radius)}
    {bend_x, bend_y} = {(x1 + x2) / 2 - (y2 - y1) * 0.12, (y1 + y2) / 2 + (x2 - x1) * 0.12}
    "M#{x1} #{y1}Q#{round(bend_x)} #{round(bend_y)} #{x2} #{y2}"
  end

  defp x(firm, radius), do: round(@center + radius * :math.sin(angle(firm)))
  defp y(firm, radius), do: round(@center - radius * :math.cos(angle(firm)))
  defp angle(firm), do: 2 * :math.pi() * (firm - 1) / length(@firms)

  defp line_styles(:unchanged), do: "stroke-grey-400"
  defp line_styles(:reduced), do: "stroke-black stroke-2"
  defp line_styles(:gone), do: "stroke-black stroke-2 [stroke-dasharray:5_4]"
end
