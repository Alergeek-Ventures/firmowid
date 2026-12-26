defmodule FirmowidWeb.Development.Views.Toasts do
  @moduledoc """
  Development-only gallery of the app's toasts: the few shapes a toast takes, each of which can be
  fired for real, and every message found in the source, grouped by area.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Core.Toast
  alias FirmowidWeb.Development.ToastCatalog
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.JS

  @guide_path "/development"

  @areas %{
    "admin" => "Panel administratora",
    "analysis" => "Analiza",
    "auth" => "Logowanie",
    "bank_sync" => "Połączenie z bankiem",
    "billing" => "Abonament",
    "delegations" => "Delegacje pracownika",
    "documents" => "Dokumenty",
    "hours_record" => "Ewidencja godzin",
    "inbox" => "Skrzynka",
    "infrastructure" => "Dostęp i pliki",
    "invoicing" => "Faktury i transakcje",
    "ksef" => "Połączenie z KSeF",
    "management" => "Zarządzanie",
    "onboarding" => "Zakładanie konta",
    "organization" => "Organizacja",
    "settings" => "Ustawienia",
    "terms" => "Regulamin",
    "timetracker" => "Czas pracy"
  }

  @impl true
  def mount(_params, _session, socket) do
    {written, dynamic} = Enum.split_with(ToastCatalog.list(), & &1.message)

    areas =
      written
      |> Enum.uniq_by(&{&1.area, &1.kind, &1.title, &1.message, &1.action})
      |> Enum.group_by(&Map.get(@areas, &1.area, &1.area))
      |> Enum.sort()

    {:ok,
     assign(socket,
       page_title: "Toasty",
       guide_path: @guide_path,
       shapes: shapes(),
       areas: areas,
       count: areas |> Enum.map(fn {_area, toasts} -> length(toasts) end) |> Enum.sum(),
       dynamic: dynamic
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-5xl flex-col gap-12 py-8">
      <header class="flex flex-col gap-2">
        <.link navigate={@guide_path} kind="text" class="self-start">← Development</.link>
        <h1 class="text-2xl font-medium">Toasty</h1>
        <p class="max-w-prose text-sm text-grey-700">
          Zielony: zrobione. Biały: informacja albo coś trwa. Czerwony: nie udało się.
          Potwierdzenie znika po 6 sekundach, błąd i toast z akcją po 20. Każdy ma krzyżyk.
        </p>
      </header>

      <section class="flex flex-col gap-6">
        <h2 class="text-lg font-medium">Wzór</h2>
        <ul class="flex flex-col gap-6">
          <li
            :for={{shape, index} <- Enum.with_index(@shapes)}
            class="grid items-center gap-x-8 gap-y-2 md:grid-cols-[1fr_24rem_auto]"
          >
            <div>
              <h3 class="text-sm font-medium">{shape.name}</h3>
              <p class="text-sm text-grey-600">{shape.when}</p>
            </div>
            <.toast id={"shape-#{index}"} toast={shape} />
            <.button
              type="button"
              variant="tertiary"
              size="small"
              phx-click="show"
              phx-value-index={index}
              class="justify-self-start"
            >
              Pokaż
            </.button>
          </li>
        </ul>
      </section>

      <section class="flex flex-col gap-8">
        <h2 class="text-lg font-medium">Wszystkie komunikaty ({@count})</h2>
        <div :for={{area, toasts} <- @areas} class="flex flex-col gap-4">
          <h3 class="text-sm font-medium">{area}</h3>
          <ul class="grid items-start gap-x-8 gap-y-4 md:grid-cols-2">
            <li :for={toast <- toasts} class="flex min-w-0 flex-col gap-1">
              <.toast id={"toast-" <> toast.source} toast={toast} />
              <p class="truncate text-xs text-grey-600" title={toast.source}>{toast.source}</p>
            </li>
          </ul>
        </div>
      </section>

      <section class="flex flex-col gap-4">
        <h2 class="text-lg font-medium">Treść zależna od danych ({length(@dynamic)})</h2>
        <ul class="grid gap-1 text-xs text-grey-600 md:grid-cols-2">
          <li :for={toast <- @dynamic} class="truncate" title={toast.source}>{toast.source}</li>
        </ul>
      </section>
    </div>
    """
  end

  @impl true
  def handle_event("show", %{"index" => index}, socket) do
    shape = Enum.at(socket.assigns.shapes, String.to_integer(index))

    if shape[:flash?] do
      {:noreply, put_flash(socket, shape.kind, shape.message)}
    else
      LiveToast.send_toast(shape.kind, shape.message, title: shape.title, action: action(shape))
      {:noreply, socket}
    end
  end

  def handle_event("undo", _params, socket), do: {:noreply, socket}

  attr :id, :string, required: true
  attr :toast, :map, required: true

  # The toast's own classes and content, in the page instead of floating over it.
  defp toast(assigns) do
    assigns =
      assign(assigns, :toast_class, Toast.toast_class_fn(%{kind: assigns.toast.kind, rest: %{}}))

    ~H"""
    <div class="w-full max-w-96">
      <div
        id={@id}
        data-kind={@toast.kind}
        class={["z-0!", @toast_class]}
      >
        <Toast.toast_content
          id={@id}
          kind={@toast.kind}
          title={@toast.title}
          body={@toast.message}
          icon={nil}
          flash={%{}}
          action={action(@toast)}
        />
      </div>
    </div>
    """
  end

  defp action(%{action: :undo}) do
    fn assigns ->
      ~H"""
      <Toast.undo_action on_click={JS.push("undo")} />
      """
    end
  end

  defp action(%{action: :view} = toast) do
    fn assigns ->
      assigns = assign(assigns, :label, toast[:label])

      ~H"""
      <Toast.view_action navigate={Navigation.invoices_list_path()} label={@label} />
      """
    end
  end

  defp action(_toast), do: nil

  defp shapes do
    [
      %{
        name: "Zrobione",
        when: "Krok użytkownika się udał.",
        kind: :success,
        title: nil,
        message: gettext("Changes saved."),
        action: nil
      },
      %{
        name: "Zrobione, można cofnąć",
        when: "Krok da się odwrócić.",
        kind: :success,
        title: nil,
        message: gettext("Item is back in the inbox."),
        action: :undo
      },
      %{
        name: "Zrobione, dalszy krok",
        when: "Jest dokąd pójść: następny element serii.",
        kind: :success,
        title: nil,
        message: gettext("Payment matched."),
        action: :view,
        label: gettext("Next cost")
      },
      %{
        name: "Zrobione, ze szczegółem",
        when: "Tytuł mówi, co się stało, a tekst, czego dotyczy.",
        kind: :success,
        title: gettext("Invoice uploaded"),
        message: "2026-12-05 / OVH Cloud",
        action: :view
      },
      %{
        name: "Informacja",
        when: "Coś trwa albo nic nie trzeba robić.",
        kind: :info,
        title: nil,
        message: gettext("The files are being processed and will be available in Firmowid in a few moments."),
        action: nil
      },
      %{
        name: "Błąd",
        when: "Krok się nie udał.",
        kind: :error,
        title: nil,
        message: gettext("Could not save the changes. Refresh the page and try again."),
        action: nil
      },
      %{
        name: "Błąd ze szczegółem",
        when: "Tytuł mówi, co się nie udało, a tekst, dlaczego.",
        kind: :error,
        title: gettext("Invalid document"),
        message:
          gettext(
            "The file %{filename} does not contain the required data. Make sure you are uploading an invoice, receipt or bill.",
            filename: "faktura-12-2026.pdf"
          ),
        action: nil
      },
      %{
        name: "Błąd po przejściu na inną stronę",
        when: "Komunikat Phoenixa, który przetrwał przejście. Wygląda i znika jak każdy inny.",
        kind: :error,
        title: nil,
        message: gettext("Invoice not found."),
        action: nil,
        flash?: true
      }
    ]
  end
end
