defmodule FirmowidWeb.Management.Views.CounterpartyMerge do
  @moduledoc """
  Merges a counterparty with its duplicate: the user picks the other one and which of the two stays,
  and sees the result before confirming, because a merge cannot be undone.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.SearchableSelect
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Changes.MergeDuplicate
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :counterparties}

  @counts [
    :sales_invoice_count,
    :cost_invoice_count,
    :pro_forma_count,
    :expected_invoice_count,
    :project_count
  ]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.counterparty_merge_params(params)

    counterparties =
      Invoicing.list_counterparties!(%{status: :active},
        load: [:display_label | @counts],
        scope: scope
      )

    counterparty = Enum.find(counterparties, &(&1.id == id))

    if counterparty && Ash.can?({Counterparty, :merge}, scope) do
      candidates = Enum.filter(counterparties, &(MergeDuplicate.check(counterparty, &1) == :ok))

      {:ok,
       socket
       |> assign(:page_title, gettext("Merge counterparties"))
       |> assign(:params, params)
       |> assign(:counterparty, counterparty)
       |> assign(:candidates, candidates)
       |> assign(
         :options,
         options(candidates, CounterpartyDetection.duplicates_among(counterparty, counterparties))
       )
       |> choose(params["duplikat"], nil)}
    else
      {:ok, push_navigate(socket, to: Navigation.counterparty_path(id, params))}
    end
  end

  @impl true
  # Another choice of the pair suggests anew which one stays.
  def handle_event("choose", %{"_target" => ["merge", "duplicate_id"], "merge" => merge}, socket),
    do: {:noreply, choose(socket, merge["duplicate_id"], nil)}

  def handle_event("choose", %{"merge" => merge}, socket),
    do: {:noreply, choose(socket, merge["duplicate_id"], merge["kept_id"])}

  def handle_event("merge", _params, %{assigns: %{kept: kept, duplicate: duplicate}} = socket) when kept != nil do
    case Invoicing.merge_counterparty(kept, duplicate.id, scope: socket.assigns.ash_scope) do
      {:ok, _counterparty} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The counterparties were merged."))
         |> push_navigate(to: Navigation.counterparty_path(kept.id, socket.assigns.params))}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("merge", _params, socket), do: {:noreply, socket}

  # Someone may have changed either of them since the page was opened.
  defp error_message(%{errors: [%{field: :duplicate_id, message: message} | _rest]}), do: translate_error({message, []})

  defp error_message(_error), do: gettext("Could not merge the counterparties.")

  defp choose(socket, other_id, kept_id) do
    %{counterparty: counterparty, candidates: candidates} = socket.assigns
    other = Enum.find(candidates, &(&1.id == other_id))
    pair = if other, do: [counterparty, other], else: []

    kept = Enum.find(pair, suggest_kept(counterparty, other), &(&1.id == kept_id))
    duplicate = Enum.find(pair, &(&1.id != kept.id))

    socket
    |> assign(pair: pair, kept: kept, duplicate: duplicate)
    |> assign(
      :form,
      to_form(%{"duplicate_id" => other && other.id, "kept_id" => kept && kept.id}, as: :merge)
    )
  end

  defp suggest_kept(_counterparty, nil), do: nil

  defp suggest_kept(counterparty, other),
    do: Enum.max_by([counterparty, other], &{CounterpartyHelpers.identifier(&1) != "—", documents(&1)})

  defp documents(counterparty), do: @counts |> Enum.map(&Map.fetch!(counterparty, &1)) |> Enum.sum()

  defp options(candidates, similar) do
    others = candidates -- similar

    Enum.reject(
      [
        {gettext("Similar name"), select_options(similar)},
        {gettext("Other counterparties"), select_options(others)}
      ],
      fn {_group, options} -> options == [] end
    )
  end

  defp select_options(counterparties), do: Enum.map(counterparties, &{CounterpartyHelpers.identified_label(&1), &1.id})

  # TODO(design-review): provisional: a page of its own with the choice of the other counterparty,
  # two radio tiles and the result as a list. Alternative: a modal on the counterparty's page.
  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto my-4 flex w-full max-w-3xl flex-col gap-6">
      <.back navigate={Navigation.counterparty_path(@counterparty.id, @params)} class="self-start" />

      <div class="space-y-1">
        <p class="text-sm role-secondary">{@counterparty.display_label}</p>
        <h1 class="role-subpage-title">{gettext("Merge counterparties")}</h1>
        <p class="role-body text-grey-700">
          {gettext(
            "When the same client is saved twice, move everything to one counterparty. The other one goes to the archive."
          )}
        </p>
      </div>

      <.alert :if={@candidates == []} id="counterparty-merge-empty">
        {gettext(
          "There is no counterparty to merge this one with. Two counterparties can be merged when they are of the same type and at most one of them has a number (NIP, EU VAT or PESEL)."
        )}
      </.alert>

      <.form
        :if={@candidates != []}
        for={@form}
        id="counterparty-merge-form"
        phx-change="choose"
        phx-submit="merge"
        class="flex flex-col gap-6"
      >
        <section class="space-y-2 rounded-lg bg-white p-6 shadow-card">
          <label class="role-label" for={@form[:duplicate_id].id}>
            {gettext("Merge with")}
          </label>
          <.searchable_select
            field={@form[:duplicate_id]}
            options={@options}
            prompt={gettext("Choose the counterparty")}
          />
          <p class="text-sm role-secondary">
            {gettext(
              "Two counterparties with their own numbers are different clients, so they are not listed."
            )}
          </p>
        </section>

        <%= if @kept do %>
          <fieldset class="rounded-lg bg-white p-6 shadow-card">
            <legend class="float-left mb-4 w-full role-tile-title">
              {gettext("Which one stays?")}
            </legend>
            <div class="clear-both grid gap-4 sm:grid-cols-2">
              <label
                :for={counterparty <- @pair}
                class="flex min-w-0 cursor-pointer items-start gap-3 rounded-lg border border-grey-200 p-4 has-checked:border-grey-900"
              >
                <input
                  type="radio"
                  name={@form[:kept_id].name}
                  value={counterparty.id}
                  checked={counterparty.id == @kept.id}
                  class="mbs-0.5 size-4 shrink-0 border border-grey-700 text-grey-900 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
                />
                <span class="min-w-0 space-y-1 text-sm text-grey-700">
                  <span class="block font-medium wrap-anywhere text-grey-900">
                    {counterparty.display_label}
                  </span>
                  <span class="block">{number_label(counterparty)}</span>
                  <span
                    :if={counterparty.address}
                    class="block wrap-anywhere whitespace-pre-line"
                    phx-no-format
                  >{counterparty.address}</span>
                  <span class="block">{counts_label([counterparty])}</span>
                </span>
              </label>
            </div>
          </fieldset>

          <section
            id="counterparty-merge-result"
            class="space-y-4 rounded-lg bg-white p-6 shadow-card"
          >
            <h2 class="role-tile-title">{gettext("After the merge")}</h2>
            <dl class="divide-y divide-grey-200 text-sm">
              <div
                :for={{label, value} <- result_rows(@kept, @duplicate)}
                class="flex items-baseline justify-between gap-6 py-2"
              >
                <dt class="shrink-0 text-grey-700">{label}</dt>
                <dd
                  class="min-w-0 text-right wrap-anywhere whitespace-pre-line text-grey-900"
                  phx-no-format
                >{value}</dd>
              </div>
            </dl>
            <p class="text-sm text-grey-700">
              {gettext(
                "The content of issued invoices does not change. The analysis shows one counterparty under one category."
              )}
            </p>
          </section>

          <.alert tone="danger" title={gettext("This cannot be undone")}>
            {gettext(
              "%{duplicate} goes to the archive for good, with a link to %{kept}. Check that this is the same client.",
              duplicate: CounterpartyHelpers.identified_label(@duplicate),
              kept: CounterpartyHelpers.identified_label(@kept)
            )}
          </.alert>
        <% end %>

        <div class="flex flex-wrap-reverse justify-end gap-3">
          <.link
            navigate={Navigation.counterparty_path(@counterparty.id, @params)}
            kind="button"
            variant="outline"
          >
            {gettext("Cancel")}
          </.link>
          <.button
            type="submit"
            variant="secondary"
            disabled={!@kept}
            phx-disable-with={gettext("Merging...")}
          >
            {gettext("Merge counterparties")}
          </.button>
        </div>
      </.form>
    </div>
    """
  end

  defp number_label(counterparty) do
    case CounterpartyHelpers.identifier(counterparty) do
      "—" -> gettext("Without an identifier")
      identifier -> identifier
    end
  end

  defp counts_label(counterparties) do
    [invoices, pro_formas, forecasts, projects] = totals(counterparties)

    [
      ngettext("%{count} invoice", "%{count} invoices", invoices),
      pro_formas > 0 && ngettext("%{count} pro forma", "%{count} pro formas", pro_formas),
      forecasts > 0 &&
        ngettext("%{count} invoice forecast", "%{count} invoice forecasts", forecasts),
      ngettext("%{count} project", "%{count} projects", projects)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp totals(counterparties) do
    for fields <- [
          [:sales_invoice_count, :cost_invoice_count],
          [:pro_forma_count],
          [:expected_invoice_count],
          [:project_count]
        ],
        do:
          Enum.sum(
            for counterparty <- counterparties,
                field <- fields,
                do: Map.fetch!(counterparty, field)
          )
  end

  defp result_rows(kept, duplicate) do
    result = Map.merge(kept, MergeDuplicate.taken_over(kept, duplicate))

    Enum.reject(
      [
        {pgettext("counterparty", "Name"), kept.display_label},
        {gettext("Identifier"), number_label(result)},
        {gettext("Address"), result.address},
        {gettext("Email"), result.email},
        {gettext("Phone"), result.phone},
        {pgettext("moved to the counterparty", "Documents and projects"), counts_label([kept, duplicate])}
      ],
      fn {_label, value} -> value in [nil, ""] end
    )
  end
end
