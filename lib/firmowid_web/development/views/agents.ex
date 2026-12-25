defmodule FirmowidWeb.Development.Views.Agents do
  @moduledoc """
  Development-only prototype of an AI agent in a project's team: beside a person, with a
  supervisor, scope, hours and cost, and the project's result with the AI invoice counted as a
  company cost or as the project's own.

  The data is made up, because Firmowid does not record an agent's time. The results share the
  company's costs by hours, which only the assistant's project figures do today, not the Analysis
  screen. The page's route exists only in the development environment.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Analysis.ProjectProfitability
  alias Firmowid.TimeFormatter

  @guide_path "/development"

  @month ~D[2026-11-01]
  @person_hours 100
  @person_rate 120
  @ai_invoice 1200
  @agent_hours 45
  @agent_hours_elsewhere 15

  @impl true
  def mount(_params, _session, socket) do
    company_cost = [%{kind: :company}]

    project_cost = [
      project_tag("acme", @agent_hours),
      project_tag("beta", @agent_hours_elsewhere)
    ]

    # Tags are sorted by project, so the first share is Acme's.
    [%{amount: agent_cost} | _beta] = CategoryTotals.split(Decimal.new(@ai_invoice), project_cost)
    result_before = acme_result(company_cost)
    result_after = acme_result(project_cost)
    difference = Decimal.sub(result_before, result_after)

    {:ok,
     assign(socket,
       page_title: "Agent w zespole projektu",
       guide_path: @guide_path,
       team: [
         %{
           name: "Jan Kowalski",
           agent?: false,
           rate: @person_rate,
           seconds: @person_hours * 3600,
           cost: @person_hours * @person_rate
         },
         %{
           name: "Agent programista",
           agent?: true,
           rate: Decimal.div(agent_cost, @agent_hours),
           seconds: @agent_hours * 3600,
           cost: agent_cost
         }
       ],
       total_cost: Decimal.add(agent_cost, @person_hours * @person_rate),
       ai_invoice: @ai_invoice,
       agent_seconds: @agent_hours * 3600,
       agent_seconds_everywhere: (@agent_hours + @agent_hours_elsewhere) * 3600,
       result_before: result_before,
       result_after: result_after,
       difference: difference,
       carried_before: Decimal.sub(agent_cost, difference),
       break_even_seconds: agent_cost |> Decimal.mult(3600) |> Decimal.div_int(@person_rate) |> Decimal.to_integer()
     )}
  end

  # Only people's hours weigh the company's costs: an agent's would move them between projects.
  defp acme_result(ai_invoice_tags) do
    totals =
      CategoryTotals.aggregate([
        {Decimal.new(24_000), [project_tag("acme")]},
        {Decimal.new(-@person_hours * @person_rate), [project_tag("acme")]},
        {Decimal.new(15_000), [project_tag("beta")]},
        {Decimal.new(-9000), [project_tag("beta")]},
        {Decimal.new(-4000), [%{kind: :company}]},
        {Decimal.new(-@ai_invoice), ai_invoice_tags}
      ])

    tracked =
      for id <- ["acme", "beta"],
          do: %{key: {:project, id}, name: id, color: "#0F766E", seconds: @person_hours * 3600}

    %{annual: %{projects: [acme, _beta]}} =
      ProjectProfitability.from_year_summary(%{months: [%{month: @month, totals: totals}]}, %{
        @month => tracked
      })

    acme.net_profit
  end

  defp project_tag(id, weight \\ 1) do
    %{
      kind: :project,
      tag_definition_id: id,
      weight: Decimal.new(weight),
      tag_definition: %{name: id, color: "#0F766E", overhead: false}
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-4xl flex-col gap-8 p-8 max-md:px-0">
      <header class="flex flex-col items-start gap-2">
        <.link navigate={@guide_path} kind="text">← Development</.link>
        <h1 class="text-2xl font-medium">Agent w zespole projektu</h1>
        <p class="text-sm text-grey-700">
          Zmyślone dane. Firmowid nie mierzy jeszcze czasu pracy agentów.
        </p>
      </header>

      <section class="flex flex-col gap-8 rounded-sm bg-white p-4">
        <div class="flex flex-col gap-4">
          <h2 class="role-card-title">Sklep Acme, listopad 2026</h2>

          <div class="grid grid-cols-[1fr_minmax(min-content,6rem)_minmax(min-content,7rem)_minmax(min-content,6rem)] items-center gap-x-4 max-md:grid-cols-[minmax(0,1fr)_repeat(2,max-content)] max-md:gap-x-3">
            <div class="col-span-full grid grid-cols-subgrid px-2 py-1 role-table-header">
              <p>Osoba</p>
              <p class="text-right max-md:hidden">Stawka</p>
              <p class="text-right">Godziny</p>
              <p class="text-right">Koszt</p>
            </div>

            <div class="col-span-full grid grid-cols-subgrid divide-y-2 divide-grey-100 border-y-2 border-grey-100">
              <div
                :for={member <- @team}
                class="col-span-full grid grid-cols-subgrid items-center px-2 py-3"
              >
                <div class="flex min-w-0 items-center gap-4 max-md:gap-2">
                  <.avatar class="size-8 shrink-0 ring-1 ring-grey-200/50">
                    <.avatar_fallback class="bg-teal-200 text-teal-800">
                      {String.first(member.name)}
                    </.avatar_fallback>
                  </.avatar>
                  <div class="flex min-w-0 flex-col gap-1">
                    <p class="flex flex-wrap items-center gap-x-2 gap-y-1 role-card-title">
                      {member.name}
                      <.badge :if={member.agent?}>Agent</.badge>
                    </p>
                    <p :if={member.agent?} class="text-sm role-secondary">
                      Testy i poprawki w kodzie. Przełożony: Jan Kowalski
                    </p>
                  </div>
                </div>
                <p class="text-right role-body text-grey-600 tabular-nums max-md:hidden">
                  {zloty(member.rate)}/h
                </p>
                <p class="text-right role-body text-nowrap text-grey-900 tabular-nums">
                  {TimeFormatter.format_duration(member.seconds)}
                </p>
                <p class="text-right role-body text-nowrap text-grey-900 tabular-nums">
                  {zloty(member.cost)}
                </p>
              </div>
            </div>

            <%!-- No sum of hours: a person's and an agent's hours are not the same work. --%>
            <div class="col-span-full grid grid-cols-subgrid items-center p-2">
              <p class="role-label">Razem</p>
              <p class="-col-end-1 text-right role-amount text-nowrap">{zloty(@total_cost)}</p>
            </div>
          </div>

          <p class="px-2 text-sm role-secondary">
            Faktura za AI: {zloty(@ai_invoice)} za {TimeFormatter.format_duration(
              @agent_seconds_everywhere
            )} agenta w dwóch projektach, z tego {TimeFormatter.format_duration(@agent_seconds)} tutaj.
          </p>
        </div>

        <div class="flex flex-col gap-4 px-2">
          <h2 class="role-card-title">Wynik projektu</h2>
          <dl class="grid grid-cols-2 gap-4 sm:max-w-md">
            <div class="flex flex-col gap-1">
              <dt class="text-sm role-secondary">AI w kosztach firmy</dt>
              <dd class="role-amount">{zloty(@result_before)}</dd>
            </div>
            <div class="flex flex-col gap-1">
              <dt class="text-sm role-secondary">Agent w projekcie</dt>
              <dd class="role-amount">{zloty(@result_after)}</dd>
            </div>
          </dl>
          <p class="role-body">
            Różnica to {zloty(@difference)}, bo {zloty(@carried_before)} tej faktury projekt niósł już w kosztach firmy.
          </p>
          <p class="role-body">
            W tym projekcie agent zwraca się, gdy oszczędza co najmniej {TimeFormatter.format_duration(
              @break_even_seconds
            )} pracy Jana miesięcznie.
          </p>
        </div>
      </section>
    </div>
    """
  end

  defp zloty(amount), do: :PLN |> Money.new(amount) |> Money.to_string!(fractional_digits: 0)
end
