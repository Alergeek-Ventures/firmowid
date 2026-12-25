defmodule FirmowidWeb.Development.Views.Automations do
  @moduledoc """
  Development-only prototype of installable automations: two versions of one script by a made-up
  author, each with what it declares to read. The second one asks for more than it declares, to
  show that the sandbox stops it. Runs read the signed-in company's data and save nothing.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Assistant.Automations

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Automatyzacje",
       guide_path: "/development",
       automations: Automations.all(),
       running: nil,
       outcomes: %{}
     )}
  end

  @impl true
  def handle_event("run", %{"version" => version}, socket) do
    automation = Enum.find(socket.assigns.automations, &(&1.version == version))
    scope = socket.assigns.ash_scope

    {:noreply,
     socket
     |> assign(:running, version)
     |> start_async(:run, fn -> Automations.run(automation, scope) end)}
  end

  @impl true
  def handle_async(:run, {:ok, outcome}, socket), do: {:noreply, finish(socket, outcome)}

  def handle_async(:run, {:exit, _reason}, socket) do
    {:noreply, finish(socket, {:error, %{"error" => %{"message" => "Skrypt przerwał pracę."}}})}
  end

  defp finish(%{assigns: %{running: version}} = socket, outcome) do
    socket |> assign(:running, nil) |> update(:outcomes, &Map.put(&1, version, outcome))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-4xl min-w-0 flex-col gap-10 p-4 sm:p-8">
      <header class="flex flex-col gap-2">
        <.link navigate={@guide_path} kind="text" class="self-start">← Development</.link>
        <h1 class="text-2xl font-medium">Automatyzacje</h1>
        <p class="text-sm text-grey-700">
          Prototyp: skrypt innej firmy działa na danych Twojej firmy i ma tylko te odczyty, które zgłosił.
          Wersja 1.1 próbuje przeczytać także stawki pensji, choć tego nie zgłasza.
        </p>
      </header>

      <section
        :for={automation <- @automations}
        id={"automation-#{automation.version}"}
        class="flex flex-col gap-4 rounded-md bg-white p-5"
      >
        <header class="flex flex-wrap items-start justify-between gap-4">
          <div class="flex min-w-0 flex-col gap-1">
            <h2 class="text-lg font-medium">{automation.name} {automation.version}</h2>
            <p class="text-sm text-grey-700">Autor: {automation.author}</p>
          </div>
          <.button
            phx-click="run"
            phx-value-version={automation.version}
            disabled={@running != nil}
          >
            {if @running == automation.version, do: "Działa…", else: "Uruchom"}
          </.button>
        </header>
        <p class="text-sm">{automation.description}</p>

        <div class="flex flex-col gap-1 text-sm">
          <h3 class="font-medium">Co odczyta</h3>
          <ul class="list-disc pl-5">
            <li :for={{operation, reveals} <- automation.operations}>
              {reveals} <code class="break-all text-grey-700">({operation})</code>
            </li>
          </ul>
        </div>

        <.outcome :if={outcome = @outcomes[automation.version]} outcome={outcome} />

        <details class="text-sm">
          <summary class="cursor-pointer font-medium">Kod</summary>
          <pre class="mt-2 overflow-x-auto rounded-lg bg-grey-100 p-4 text-xs">{automation.code}</pre>
        </details>
      </section>
    </div>
    """
  end

  attr :outcome, :any, required: true

  defp outcome(%{outcome: {:ok, %{"result" => %{"rows" => []}}}} = assigns) do
    ~H"""
    <.alert>
      Skrypt niczego nie znalazł. Wśród firm przykładowych projekty ma Biuro Cyfrowe.
    </.alert>
    """
  end

  defp outcome(%{outcome: {:ok, %{"result" => %{"columns" => columns, "rows" => rows}}}} = assigns) do
    assigns = assign(assigns, columns: columns, rows: rows)

    ~H"""
    <div class="overflow-x-auto">
      <table class="w-full text-left text-sm">
        <thead>
          <tr class="border-b border-grey-200">
            <th :for={column <- @columns} class="py-2 pr-4 font-medium">
              {column}
            </th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows} class="border-b border-grey-200">
            <td :for={cell <- row} class="py-2 pr-4 tabular-nums">{cell}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  defp outcome(%{outcome: {:error, %{"error" => error}}} = assigns) do
    assigns = assign(assigns, :error, error)

    ~H"""
    <.alert tone="danger" title="Zatrzymano: skrypt nie dokończył pracy">
      <span :if={@error["line"]}>Wiersz {@error["line"]}:</span>
      {@error["message"]}
    </.alert>
    """
  end
end
