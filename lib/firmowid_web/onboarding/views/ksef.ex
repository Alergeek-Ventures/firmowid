defmodule FirmowidWeb.Onboarding.Views.Ksef do
  @moduledoc """
  The KSeF step of the sign-up flow (Figma "06 – KSeF"): the visitor signs a request with Profil
  Zaufany and uploads it, or uploads a KSeF certificate with its key. Only these two ways; a token
  is not offered. The files, limits and messages are those of the first steps of a company; the
  connection runs on the draft (`Core.request_onboarding_ksef_document/1` and the others), in the
  background: the visitor may go on to the bank at once, the card says KSeF waits, and the stamp
  comes by itself when KSeF answers (`Core.subscribe_onboarding_draft/1`), also after the login.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.Notice
  import FirmowidWeb.Onboarding.Components.Reveal
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Ksef.CredentialMetadata
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DevPreview
  alias FirmowidWeb.Onboarding.Utilities.DraftChanges
  alias Phoenix.LiveView.JS

  # How long the stamp is left to press before the next step opens.
  @stamping_ms 700

  @impl true
  def mount(params, session, socket) do
    case DevPreview.ksef_draft(params) do
      nil -> mount_draft(session, socket)
      draft -> {:ok, mount_preview(socket, session, draft)}
    end
  end

  # Development only: the step in a state of KSeF that takes a signed file to reach, with an example company.
  defp mount_preview(socket, session, draft) do
    socket
    |> assign(
      focused: true,
      no_padding: true,
      page_title: pgettext("registration", "Connect KSeF"),
      method: :trusted_profile,
      pressed: if(draft.ksef_state == :connected, do: [:ksef], else: []),
      uploaded_file: nil,
      cert: nil,
      client_ip: session[ClientAddress.session_key()],
      requested?: false,
      restart?: false,
      preview?: true,
      onboarding_draft: draft,
      notice: if(draft.ksef_state == :failed, do: {:failure, draft.ksef_failure}),
      card: CardData.from_draft(draft),
      stamped: CardData.stamped(draft)
    )
    |> allow_uploads()
  end

  defp mount_draft(session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :ksef) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        {:ok,
         socket
         |> assign(
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Connect KSeF"),
           method: :trusted_profile,
           pressed: [],
           uploaded_file: nil,
           cert: nil,
           client_ip: session[ClientAddress.session_key()],
           requested?: false,
           restart?: false,
           notice: nil
         )
         |> allow_uploads()
         |> subscribe(draft)
         |> assign_state(draft)}
    end
  end

  # The certificate is public, so it is read as soon as it is up, to tell until when it is valid; the
  # key stays in its upload until it is sent.
  # sobelow_skip ["Traversal.FileModule"]
  # LiveView supplies managed temporary paths, never paths derived from client filenames.
  defp credential_progress(:ksef_credentials, %{done?: true} = entry, socket) do
    if String.downcase(Path.extname(entry.client_name), :ascii) == ".crt" do
      [pem] =
        consume_uploaded_entry(socket, entry, fn %{path: path} -> {:ok, [File.read!(path)]} end)

      cert = %{
        name: entry.client_name,
        size: entry.client_size,
        pem: pem,
        valid_until: valid_until(pem)
      }

      {:noreply, assign(socket, :cert, cert)}
    else
      {:noreply, socket}
    end
  end

  defp credential_progress(_name, _entry, socket), do: {:noreply, socket}

  # A file that is no certificate has no date to tell.
  defp valid_until(pem) do
    CredentialMetadata.valid_until(pem)
  rescue
    _not_a_certificate -> nil
  end

  # A step entered again keeps its uploads: allowing them anew would drop the chosen files.
  defp allow_uploads(socket) do
    uploads = socket.assigns[:uploads] || %{}

    socket
    |> then(
      &if(Map.has_key?(uploads, :ksef_credentials),
        do: &1,
        else:
          allow_upload(&1, :ksef_credentials,
            accept: ~w(.crt .key),
            max_entries: 2,
            auto_upload: true,
            progress: fn name, entry, socket -> credential_progress(name, entry, socket) end
          )
      )
    )
    |> then(
      &if(Map.has_key?(uploads, :signed_request),
        do: &1,
        else: allow_upload(&1, :signed_request, accept: ~w(.xml), max_entries: 1)
      )
    )
  end

  defp subscribe(socket, draft) do
    if connected?(socket) and not Map.get(socket.assigns, :ksef_subscribed?, false) do
      Core.subscribe_onboarding_draft(draft.id)
      assign(socket, :ksef_subscribed?, true)
    else
      socket
    end
  end

  defp assign_state(socket, draft) do
    # An answer from KSeF replaces what was said before; a new attempt clears it.
    notice =
      case draft.ksef_state do
        :failed -> {:failure, draft.ksef_failure}
        state when state in [:connecting, :connected] -> nil
        _other -> socket.assigns.notice
      end

    socket =
      assign(socket,
        onboarding_draft: draft,
        notice: notice,
        card: CardData.from_draft(draft),
        stamped: CardData.stamped(draft)
      )

    if draft.ksef_state == :connected and socket.assigns.pressed == [] do
      draft = Core.update_onboarding_draft!(draft, %{last_step: Navigation.advance(draft, :ksef)})
      Process.send_after(self(), :go_on, @stamping_ms)
      assign(socket, onboarding_draft: draft, pressed: [:ksef])
    else
      socket
    end
  end

  @impl true
  def handle_event("metoda", %{"method" => method}, socket) when method in ~w(trusted_profile certificate) do
    {:noreply, assign(socket, method: String.to_existing_atom(method), notice: nil)}
  end

  def handle_event("metoda-klawisz", %{"key" => key}, socket) when key in ["ArrowRight", "ArrowLeft"] do
    other =
      if socket.assigns.method == :trusted_profile, do: "certificate", else: "trusted_profile"

    handle_event("metoda", %{"method" => other}, socket)
  end

  def handle_event("metoda-klawisz", _params, socket), do: {:noreply, socket}

  def handle_event(event, _params, socket) when event in ["sprawdz-wniosek", "sprawdz-certyfikat"], do: {:noreply, socket}

  # The signed request is made for the request just downloaded, so it is downloaded first.
  def handle_event("pobierz", _params, socket) do
    with true <- within_limit?(socket),
         {:ok, xml} <- Core.request_onboarding_ksef_document(socket.assigns.onboarding_draft) do
      draft = Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token)

      {:noreply,
       socket
       |> assign(onboarding_draft: draft, requested?: true, restart?: false, notice: nil)
       |> push_event("download-ksef-auth-token-request", %{content: xml, filename: "wniosek.xml"})}
    else
      _refused ->
        {:noreply, put_flash(socket, :error, gettext("Could not download the document from KSeF."))}
    end
  end

  # The upload is consumed on submit, so the connecting view remembers which file went in.
  # sobelow_skip ["Traversal.FileModule"]
  # LiveView supplies managed temporary paths, never paths derived from client filenames.
  def handle_event("wyslij-wniosek", _params, socket) do
    if request_downloaded?(socket) do
      file = List.first(socket.assigns.uploads.signed_request.entries)

      signed =
        consume_uploaded_entries(socket, :signed_request, fn %{path: path}, _entry ->
          File.read(path)
        end)

      case signed do
        [xml] ->
          connect(socket, &Core.connect_onboarding_ksef_with_signed_document(&1, xml), file)

        _none ->
          {:noreply, socket}
      end
    else
      {:noreply, refuse_unrequested_file(socket)}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # LiveView supplies managed temporary paths, never paths derived from client filenames.
  def handle_event("wyslij-certyfikat", %{"private_key_password" => password}, socket) do
    files =
      consume_uploaded_entries(socket, :ksef_credentials, fn %{path: path}, entry ->
        with {:ok, contents} <- File.read(path) do
          {:ok, {String.downcase(Path.extname(entry.client_name), :ascii), contents}}
        end
      end)

    # The submit consumed the key, so the remembered certificate goes with it: whatever KSeF
    # answers, another attempt asks for both files (and the password) again.
    cert = socket.assigns.cert
    socket = assign(socket, :cert, nil)

    with %{pem: certificate} <- cert,
         {".key", key} <- List.keyfind(files, ".key", 0) do
      connect(
        socket,
        &Core.connect_onboarding_ksef_with_certificate(
          &1,
          certificate,
          key,
          blank_to_nil(password)
        ),
        nil
      )
    else
      _missing ->
        {:noreply, assign(socket, :notice, {:text, gettext("Choose a certificate and a private key.")})}
    end
  end

  def handle_event("usun-wniosek", %{"ref" => ref}, socket),
    do: {:noreply, socket |> cancel_upload(:signed_request, ref) |> assign(uploaded_file: nil)}

  def handle_event("usun-certyfikat", %{"ref" => "cert"}, socket), do: {:noreply, assign(socket, :cert, nil)}

  def handle_event("usun-certyfikat", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :ksef_credentials, ref)}

  def handle_event("zamknij", _params, socket), do: {:noreply, assign(socket, :notice, nil)}

  # Not now: no stamp, and the step is done.
  def handle_event("pomin", _params, socket) do
    draft = socket.assigns.onboarding_draft

    draft =
      Core.update_onboarding_draft!(draft, %{
        ksef_state: :skipped,
        last_step: Navigation.advance(draft, :ksef)
      })

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:ksef))}
  end

  # The wrong file went in: the attempt is given up and the upload is empty again. An answer that came in
  # meanwhile stands: the draft is read afresh, and only an attempt still under way is dropped. The jobs
  # of the given-up attempt are cancelled by their attempt mark (see the connection worker).
  def handle_event("wgraj-ponownie", _params, %{assigns: %{preview?: true}} = socket) do
    # The development preview has no draft of its own to change.
    draft = %{socket.assigns.onboarding_draft | ksef_state: :none}
    socket = assign(socket, :restart?, true)

    {:noreply,
     assign(socket,
       onboarding_draft: draft,
       card: CardData.from_draft(draft),
       stamped: CardData.stamped(draft)
     )}
  end

  def handle_event("wgraj-ponownie", _params, socket) do
    draft = Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token)

    if draft.ksef_state == :connecting do
      # The challenge goes with the attempt: a request signed for it is of no use, and the next one is downloaded.
      restart? = draft.ksef_auth_type == :generated_certificate
      draft = Core.update_onboarding_draft!(draft, %{ksef_state: :none})

      {:noreply,
       assign(socket,
         onboarding_draft: draft,
         card: CardData.from_draft(draft),
         stamped: CardData.stamped(draft),
         uploaded_file: nil,
         cert: nil,
         restart?: restart?,
         notice: nil
       )}
    else
      {:noreply, socket}
    end
  end

  # The connection goes on in the background: the visitor goes on to the bank.
  def handle_event("dalej", _params, socket) do
    draft = socket.assigns.onboarding_draft
    draft = Core.update_onboarding_draft!(draft, %{last_step: Navigation.advance(draft, :ksef)})

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:ksef))}
  end

  # An anonymous visitor may ask KSeF only so often, as they may look companies up: per address.
  @asks_per_hour 20
  defp within_limit?(socket) do
    match?(
      {:allow, _count},
      CompanyLookupRateLimiter.hit(
        "ksef:#{socket.assigns.client_ip}",
        to_timeout(hour: 1),
        @asks_per_hour
      )
    )
  end

  defp connect(socket, call, file) do
    case within_limit?(socket) && call.(socket.assigns.onboarding_draft) do
      false ->
        {:noreply, assign(socket, :notice, {:text, error_message(nil)})}

      {:ok, draft} ->
        {:noreply,
         socket
         |> assign(
           notice: nil,
           uploaded_file: file && remembered(file)
         )
         |> assign_state(draft)}

      {:error, error} ->
        # A refused signed request is told as KSeF tells it; the certificate says what was wrong.
        notice =
          if file, do: {:failure, :invalid_credentials}, else: {:text, error_message(error)}

        {:noreply, assign(socket, :notice, notice)}
    end
  end

  defp remembered(%{client_name: name, client_size: size}), do: %{name: name, size: size}

  defp blank_to_nil(value), do: if(String.trim(value || "") == "", do: nil, else: value)

  # A validation words its refusal in English, as a message to translate (see `gettext_noop`).
  defp error_message(%{errors: [%{message: message} = error | _]}) when is_binary(message),
    do: Gettext.gettext(Firmowid.Gettext, message, Map.get(error, :vars, []))

  defp error_message(_error), do: gettext("Could not sign in to KSeF. Check the files and the key password.")

  @impl true
  def handle_info(:go_on, socket), do: {:noreply, push_patch(socket, to: Navigation.next_path(:ksef))}

  def handle_info({:onboarding_draft_changed, %{id: id}}, %{assigns: %{onboarding_draft: %{id: id}}} = socket) do
    DraftChanges.reload(socket, &assign_state/2)
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp notice_body({:failure, failure}), do: failure_message(failure)
  defp notice_body({:text, text}), do: text
  defp notice_body({:hint, text}), do: text

  defp notice_title({:hint, _text}), do: nil
  defp notice_title(_notice), do: pgettext("registration", "KSeF rejected the file.")

  # A signed request answers the challenge of the request the draft was given; with none, there is nothing the
  # file could answer, and KSeF is not asked.
  defp request_downloaded?(%{assigns: %{preview?: true}}), do: true

  defp request_downloaded?(socket),
    do: not is_nil(Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token).ksef_challenge)

  defp refuse_unrequested_file(socket) do
    socket =
      Enum.reduce(
        socket.assigns.uploads.signed_request.entries,
        socket,
        &cancel_upload(&2, :signed_request, &1.ref)
      )

    assign(socket,
      notice:
        {:hint,
         pgettext(
           "registration",
           "First download the access request, sign it and upload the signed file."
         )}
    )
  end

  defp failure_message(:certificate_limit_exhausted), do: gettext("The KSeF certificate limit has been reached.")

  defp failure_message(:invalid_credentials),
    do:
      pgettext(
        "registration",
        "The file has no valid signature or was changed after signing. Sign the downloaded request again and upload it once more."
      )

  defp failure_message(:authentication_failed), do: gettext("KSeF authentication failed.")

  defp failure_message(_failure), do: gettext("An error occurred while generating the KSeF certificate.")

  defp file_size(bytes) when is_integer(bytes), do: "#{max(1, div(bytes + 1023, 1024))} KB"
  defp file_size(_bytes), do: ""

  defp upload_error(:too_large), do: gettext("The file is too large.")
  defp upload_error(:too_many_files), do: gettext("Choose exactly two files.")
  defp upload_error(:not_accepted), do: gettext("Only .crt and .key files are allowed.")
  defp upload_error(_error), do: gettext("The file could not be uploaded.")

  defp request_error(:too_many_files), do: gettext("You can upload only one file.")
  defp request_error(:not_accepted), do: gettext("Only .xml files are allowed.")
  defp request_error(error), do: upload_error(error)

  defp credential_entries(entries, extension),
    do: Enum.filter(entries, &String.ends_with?(String.downcase(&1.client_name || ""), extension))

  defp failed?(upload), do: Enum.any?(upload.entries, &(upload_errors(upload, &1) != []))

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-ksef"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:ksef)}
      back={Navigation.previous_path(:ksef)}
      back_id="ksef-back"
      back_patch
      login_path={Navigation.header_login_path(@onboarding_draft, :ksef)}
      card={@card}
      stamped={@stamped}
      pressed={@pressed}
      active={:ksef}
      industry={@onboarding_draft.industry || :services}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold text-grey-900 lg:text-[42px]/12">
          {pgettext("registration", "Connect KSeF.")}
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext(
            "registration",
            "Invoices will arrive by themselves: cost invoices from the last 30 days will appear in Firmowid, and you'll send sales invoices with one click."
          )}
        </p>
      </div>

      <.method_tabs method={@method} />
      <%= cond do %>
        <% @onboarding_draft.ksef_state == :connecting -> %>
          <.connecting_frame {assigns} />
        <% @method == :certificate -> %>
          <.certificate_form {assigns} />
        <% true -> %>
          <.request_form {assigns} />
      <% end %>

      <:action>
        <.submit_button {assigns} submit_id={nil} class="" />
      </:action>
    </.step_page>
    """
  end

  # The steps of the form give way to the progress of the connection, in the same frame. The way back
  # is a line under it, as the ways on stand under the button.
  defp connecting_frame(assigns) do
    ~H"""
    <div class="flex flex-col gap-6">
      <div
        id="ksef-connecting"
        class="flex flex-col gap-5 rounded border border-grey-200 bg-white p-6"
      >
        <%!-- The way back stands in the frame's header, at the right: beside the first row the steps would run into it. --%>
        <.button
          id="ksef-reupload"
          variant="unstyled"
          type="button"
          phx-click="wgraj-ponownie"
          aria-label={pgettext("registration", "Upload another file")}
          class="relative -mb-2 inline-flex cursor-pointer items-center gap-1 self-end rounded text-sm/[1.125rem] font-medium text-grey-700 after:absolute after:-inset-x-2 after:top-[-18px] after:-bottom-3 after:content-[''] hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black lg:after:hidden"
        >
          <svg
            class="size-4"
            viewBox="0 0 16 16"
            fill="none"
            stroke="currentColor"
            stroke-width="1.33"
            stroke-linecap="round"
            stroke-linejoin="round"
            aria-hidden="true"
          >
            <path d="M6 9.333 3.333 6.667 6 4" />
            <path d="M3.333 6.667h7.334a2.667 2.667 0 0 1 0 5.333H10" />
          </svg>
          {pgettext("registration", "Upload another file")}
        </.button>
        <ol class="flex flex-col gap-3.5 text-[0.9375rem]">
          <.timeline_item state={:done} title={gettext("Authorization request sent")} />
          <.timeline_item
            state={:running}
            title={gettext("KSeF is issuing a certificate for Firmowid")}
          />
          <.timeline_item
            state={:waiting}
            title={gettext("Cost and sales invoices from the last 30 days")}
          />
        </ol>
      </div>
      <.footer {assigns} disabled />
    </div>
    """
  end

  attr :state, :atom, required: true, values: [:done, :running, :waiting]
  attr :title, :string, required: true

  defp timeline_item(assigns) do
    ~H"""
    <li class={["flex items-start gap-3", @state == :waiting && "text-grey-500"]}>
      <span
        :if={@state == :done}
        class="grid size-5.5 shrink-0 place-items-center rounded-full bg-moss-200 text-moss-700"
      >
        <Lucideicons.check class="size-3.5" aria-hidden="true" />
      </span>
      <span
        :if={@state == :running}
        class="size-5.5 shrink-0 rounded-full border-2 border-moss-200 border-t-moss-700 motion-safe:animate-spin"
      ></span>
      <span
        :if={@state == :waiting}
        class="size-5.5 shrink-0 rounded-full border-[1.5px] border-dashed border-grey-400"
      ></span>
      <span>{@title}</span>
    </li>
    """
  end

  defp connecting?(draft), do: draft.ksef_state in [:connecting, :connected]

  attr :method, :atom, required: true

  defp method_tabs(assigns) do
    ~H"""
    <div
      role="tablist"
      aria-label={gettext("KSeF authentication method")}
      class="flex h-9 w-full items-center gap-0.5 overflow-hidden rounded border border-grey-200 bg-white max-md:h-12"
    >
      <.button
        :for={
          {label, method} <- [
            {gettext("Trusted Profile"), :trusted_profile},
            {gettext("KSeF certificate"), :certificate}
          ]
        }
        id={"ksef-tab-#{method}"}
        role="tab"
        variant="unstyled"
        type="button"
        tabindex={if @method == method, do: "0", else: "-1"}
        aria-selected={to_string(@method == method)}
        phx-click="metoda"
        phx-keydown="metoda-klawisz"
        phx-value-method={method}
        class={[
          "flex h-full flex-1 cursor-pointer items-center justify-center px-3 text-sm font-medium transition-colors focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-black",
          if(@method == method,
            do: "rounded-l-[2px] bg-grey-200 text-grey-900",
            else: "rounded-full text-grey-700 hover:bg-grey-50"
          )
        ]}
      >
        {label}
      </.button>
    </div>
    """
  end

  # The way to sign is set in medium weight inside the sentence, as in Figma.
  defp sign_hint(assigns) do
    [before, after_profile] =
      String.split(
        pgettext(
          "registration",
          "Sign the downloaded file with %{profile} or a qualified signature.",
          profile: "\u0001"
        ),
        "\u0001"
      )

    assigns = assign(assigns, before: before, after_profile: after_profile)

    ~H"""
    {@before}<.link
      kind="unstyled"
      external="https://podpis.gov.pl/podpisz-dokument-elektronicznie/"
      target="_blank"
      rel="noopener noreferrer"
      class="font-medium text-grey-900 underline underline-offset-2"
    >{pgettext("registration", "Trusted Profile (instrumental)")}</.link>{@after_profile}
    """
  end

  # How to get the certificate, as the old first steps say it: where to generate it and for what purpose.
  defp certificate_hint(assigns) do
    [before, between, after_purpose] =
      String.split(
        gettext("Go to %{link}, sign in and generate a certificate with the purpose %{purpose}.",
          link: "\u0001",
          purpose: "\u0002"
        ),
        ~r/\x{1}|\x{2}/
      )

    assigns = assign(assigns, before: before, between: between, after_purpose: after_purpose)

    ~H"""
    {@before}<.link
      kind="unstyled"
      external="https://ap.ksef.mf.gov.pl/web/"
      target="_blank"
      rel="noopener noreferrer"
      class="font-medium text-grey-900 underline underline-offset-2"
    >KSeF</.link>{@between}<span class="font-medium text-grey-900">„Uwierzytelnienie w systemie KSeF”</span>{@after_purpose}
    """
  end

  defp request_form(assigns) do
    assigns = assign(assigns, :upload, assigns.uploads.signed_request)

    ~H"""
    <.form
      for={%{}}
      id="ksef-request-form"
      role="tabpanel"
      phx-change="sprawdz-wniosek"
      phx-submit="wyslij-wniosek"
      class="flex flex-col gap-6"
    >
      <div class="flex flex-col gap-5 rounded border border-grey-200 bg-white p-6">
        <%!-- After the wrong file was given up, the request has to be downloaded and signed again: this is told
        in the frame, above the step, and goes when the new request is downloaded. --%>
        <div id="ksef-restart" role="status" class="contents">
          <.reveal :if={@restart?} id="reveal-ksef-restart" gap={false}>
            <.notice
              id="ksef-restart-notice"
              kind={:info}
              on_white
              body={
                pgettext(
                  "registration",
                  "Download the request again and sign it - the previous one will no longer be valid."
                )
              }
            />
          </.reveal>
        </div>
        <div class="flex items-center gap-3">
          <.step_number n={1} />
          <.button
            variant="unstyled"
            id="download-ksef-request"
            type="button"
            phx-hook="KsefAuthDownload"
            phx-click="pobierz"
            class="cursor-pointer text-left text-sm font-medium text-grey-700 underline-offset-4 transition-colors hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
          >
            {gettext("Download the access request")}
          </.button>
        </div>
        <div class="flex items-start gap-3">
          <.step_number n={2} />
          <div class="flex min-w-0 flex-col gap-0.5">
            <p class="text-sm/6 font-medium text-grey-900">{gettext("Sign the file")}</p>
            <p class="text-sm/5 text-grey-600">
              <.sign_hint />
            </p>
          </div>
        </div>
        <%!-- The upload stands under the heading of the step, across the whole width of the frame's content, so its
        margins are even on both sides (Figma indents it under the text: a proposal). --%>
        <div class="flex flex-col gap-2">
          <div class="flex items-start gap-3">
            <.step_number n={3} />
            <p class="text-sm/6 font-medium text-grey-900">{gettext("Upload the signed file")}</p>
          </div>
          <div class="flex min-w-0 flex-col gap-2">
            <div class="flex flex-col gap-1 rounded has-[input:focus-visible]:outline-2 has-[input:focus-visible]:outline-offset-2 has-[input:focus-visible]:outline-black">
              <%= cond do %>
                <% @upload.entries != [] -> %>
                  <div :for={entry <- @upload.entries} class="flex flex-col gap-1">
                    <.file_row
                      name={entry.client_name}
                      size={entry.client_size}
                      note={pgettext("registration", "Trusted Profile signature")}
                      remove="usun-wniosek"
                      ref={entry.ref}
                    />
                    <p
                      :for={error <- upload_errors(@upload, entry)}
                      class="text-sm text-brick-700"
                      role="alert"
                    >
                      {request_error(error)}
                    </p>
                  </div>
                <% @uploaded_file && connecting?(@onboarding_draft) -> %>
                  <.file_row
                    name={@uploaded_file.name}
                    size={@uploaded_file.size}
                    note={pgettext("registration", "Trusted Profile signature")}
                  />
                <% true -> %>
                  <label
                    for={@upload.ref}
                    phx-drop-target={@upload.ref}
                    class="flex cursor-pointer flex-col items-center justify-center gap-1 rounded border border-dashed border-grey-300 bg-grey-50 px-4 py-5 text-center transition-colors hover:border-grey-500 active:opacity-80"
                  >
                    <Lucideicons.upload class="size-5 text-grey-900" aria-hidden="true" />
                    <span class="text-sm/5 font-medium text-grey-900">{gettext("Drag the .xml file")}</span>
                    <span class="flex items-center gap-1">
                      <span class="text-sm/[1.125rem] text-grey-600">{pgettext(
                        "upload-dropzone",
                        "or"
                      )}</span>
                      <span class="text-sm/[1.125rem] font-medium text-grey-700 underline-offset-4 hover:underline">{gettext(
                        "choose from disk"
                      )}</span>
                    </span>
                  </label>
              <% end %>
              <.live_file_input upload={@upload} class="sr-only" />
            </div>
            <p :for={error <- upload_errors(@upload)} class="text-sm text-brick-700" role="alert">
              {request_error(error)}
            </p>
          </div>
        </div>
      </div>
      <.footer {assigns} disabled={@upload.entries == [] or failed?(@upload)} />
    </.form>
    """
  end

  defp certificate_form(assigns) do
    upload = assigns.uploads.ksef_credentials
    certs = credential_entries(upload.entries, ".crt")
    keys = credential_entries(upload.entries, ".key")
    cert = assigns.cert

    assigns =
      assign(assigns,
        upload: upload,
        certs: certs,
        keys: keys,
        cert: cert,
        rejected: upload.entries -- (certs ++ keys)
      )

    ~H"""
    <.form
      for={%{}}
      id="ksef-certificate-form"
      role="tabpanel"
      phx-change="sprawdz-certyfikat"
      phx-submit="wyslij-certyfikat"
      class="flex flex-col gap-6"
    >
      <div class="flex flex-col gap-4 rounded border border-grey-200 bg-white p-6">
        <div class="flex flex-col gap-0.5">
          <p class="text-sm/6 font-medium text-grey-900">{gettext("Generate a KSeF certificate")}</p>
          <p class="text-sm/5 text-grey-600"><.certificate_hint /></p>
        </div>
        <p class="text-sm/5 text-grey-600">
          {pgettext(
            "registration",
            "Do you already have a certificate from the KSeF Taxpayer Application? Upload it together with the private key."
          )}
        </p>
        <div class="flex flex-col gap-3 rounded has-[input:focus-visible]:outline-2 has-[input:focus-visible]:outline-offset-2 has-[input:focus-visible]:outline-black">
          <div class="flex flex-col gap-1.5">
            <p class="text-sm/5 text-grey-700">{gettext("Certificate (.crt)")}</p>
            <.certificate_file :if={@cert} cert={@cert} />
            <.credential :if={!@cert} entries={@certs} upload={@upload} />
          </div>
          <div class="flex flex-col gap-1.5">
            <p class="text-sm/5 text-grey-700">{gettext("Private key (.key)")}</p>
            <.credential entries={@keys} upload={@upload} />
          </div>
          <.credential_file :for={entry <- @rejected} entry={entry} upload={@upload} />
          <.live_file_input upload={@upload} class="sr-only" />
        </div>
        <p :for={error <- upload_errors(@upload)} class="text-sm text-brick-700" role="alert">
          {upload_error(error)}
        </p>
        <div class="relative">
          <.onboarding_field
            id="ksef-key-password"
            name="private_key_password"
            type="password"
            label={pgettext("registration", "Key password")}
            placeholder={pgettext("registration", "Password set when generating the key")}
            autocomplete="off"
          />
          <.button
            variant="unstyled"
            type="button"
            id="show-key-password"
            phx-click={JS.toggle_attribute({"type", "password", "text"}, to: "#ksef-key-password")}
            aria-label={pgettext("registration", "Show or hide the password")}
            class="absolute top-[25px] right-1 flex size-9 cursor-pointer items-center justify-center rounded-sm text-grey-700 hover:text-grey-900"
          >
            <Lucideicons.eye class="size-4" aria-hidden="true" />
          </.button>
        </div>
      </div>
      <.footer {assigns} disabled={is_nil(@cert) or @keys == [] or failed?(@upload)} />
    </.form>
    """
  end

  attr :entries, :list, required: true
  attr :upload, :any, required: true

  defp credential(%{entries: []} = assigns) do
    ~H"""
    <label
      for={@upload.ref}
      phx-drop-target={@upload.ref}
      class="flex cursor-pointer flex-wrap items-center justify-center gap-x-2 gap-y-1 rounded border border-dashed border-grey-300 bg-grey-50 p-3 text-center transition-colors hover:border-grey-500 active:opacity-80"
    >
      <Lucideicons.upload class="size-4 shrink-0 text-grey-600" aria-hidden="true" />
      <span class="text-sm/[1.125rem] text-grey-600">{pgettext("upload-dropzone", "Drag a file or")}</span>
      <span class="text-sm/[1.125rem] font-medium text-grey-700 underline-offset-4 hover:underline">{gettext(
        "choose from disk"
      )}</span>
    </label>
    """
  end

  defp credential(assigns) do
    ~H"""
    <.credential_file :for={entry <- @entries} entry={entry} upload={@upload} />
    """
  end

  attr :cert, :map, required: true

  defp certificate_file(assigns) do
    ~H"""
    <.file_row
      name={@cert.name}
      size={@cert.size}
      note={@cert.valid_until && valid_until_note(@cert.valid_until)}
      remove="usun-certyfikat"
      ref="cert"
    />
    """
  end

  defp valid_until_note(date),
    do: pgettext("registration", "valid until %{date}", date: Calendar.strftime(date, "%d.%m.%Y"))

  attr :entry, :map, required: true
  attr :upload, :any, required: true

  defp credential_file(assigns) do
    ~H"""
    <div class="flex flex-col gap-1">
      <.file_row
        name={@entry.client_name}
        size={@entry.client_size}
        remove="usun-certyfikat"
        ref={@entry.ref}
      />
      <p :for={error <- upload_errors(@upload, @entry)} class="text-sm text-brick-700" role="alert">
        {upload_error(error)}
      </p>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :size, :integer, default: nil
  attr :note, :string, default: nil
  attr :remove, :string, default: nil
  attr :ref, :string, default: nil

  defp file_row(assigns) do
    ~H"""
    <div class="flex items-center gap-3 rounded border border-grey-200 bg-white p-3">
      <Lucideicons.file_text class="size-5 shrink-0 text-grey-700" aria-hidden="true" />
      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
        <p class="truncate text-sm/5 font-medium text-grey-900" title={@name}>{@name}</p>
        <p class="text-xs/4 text-grey-600">
          {file_size(@size)}
          <%= if @note do %>
            · {@note}
          <% end %>
        </p>
      </div>
      <.button
        :if={@remove}
        variant="unstyled"
        type="button"
        phx-click={@remove}
        phx-value-ref={@ref}
        aria-label={gettext("Remove the file")}
        class="grid size-4 shrink-0 cursor-pointer place-items-center rounded text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
      >
        <Lucideicons.x class="size-4" aria-hidden="true" />
      </.button>
    </div>
    """
  end

  attr :n, :integer, required: true

  defp step_number(assigns) do
    ~H"""
    <span
      class="grid size-6 shrink-0 place-items-center rounded-full bg-grey-100 text-xs font-medium text-grey-700"
      aria-hidden="true"
    >{@n}</span>
    """
  end

  defp footer(assigns) do
    ~H"""
    <%!-- 24px between what stands above the button and the button, as in Figma; the line under it is 12px away. --%>
    <div class="flex w-full flex-col gap-6">
      <.notice
        :if={@notice}
        id="ksef-notice"
        kind={:error}
        title={notice_title(@notice)}
        body={notice_body(@notice)}
        dismiss="zamknij"
      />
      <%!-- Connecting goes on in the background: the way on to the bank is a line like the one that skips the step. --%>
      <.submit_button {assigns} class="max-lg:hidden" />
      <p
        :if={@onboarding_draft.ksef_state == :connecting}
        class="-mt-3 flex flex-wrap items-center gap-1.5 text-sm/[1.125rem]"
      >
        <span class="text-grey-600">{pgettext("registration", "Don't want to wait?")}</span>
        <.button
          id="ksef-next"
          variant="unstyled"
          type="button"
          phx-click="dalej"
          class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          {pgettext("registration", "Go to connecting the bank")}
        </.button>
      </p>
      <p
        :if={@onboarding_draft.ksef_state not in [:connecting, :connected]}
        class="-mt-3 flex flex-wrap items-center gap-1.5 text-sm/[1.125rem]"
      >
        <span class="text-grey-600">{gettext("Don't have access right now?")}</span>
        <.button
          id="ksef-skip"
          variant="unstyled"
          type="button"
          phx-click="pomin"
          class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          {gettext("I will do it later")}
        </.button>
      </p>
    </div>
    """
  end

  defp submit_button(assigns) do
    form =
      if assigns.method == :certificate, do: "ksef-certificate-form", else: "ksef-request-form"

    upload =
      if assigns.method == :certificate,
        do: assigns.uploads.ksef_credentials,
        else: assigns.uploads.signed_request

    disabled? =
      connecting?(assigns.onboarding_draft) or
        if(assigns.method == :certificate,
          do:
            is_nil(assigns.cert) or
              credential_entries(upload.entries, ".key") == [],
          else: upload.entries == []
        ) or failed?(upload)

    assigns = assign(assigns, form: form, disabled?: disabled?)

    ~H"""
    <.button
      id={Map.get(assigns, :submit_id, "ksef-submit")}
      variant="special"
      type="submit"
      form={@form}
      disabled={@disabled?}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {if connecting?(@onboarding_draft),
        do: pgettext("registration", "Connecting to KSeF..."),
        else: pgettext("registration", "Connect to KSeF")}
    </.button>
    """
  end
end
