defmodule FirmowidWeb.Management.Views.Delegation do
  @moduledoc "Management view for an employee's business-trip order and submitted settlement."

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link

  import FirmowidWeb.Delegations.Components.Delegation,
    only: [date_range: 1, detail_row: 1, settlement_summary: 1]

  import FirmowidWeb.Delegations.Components.Settlement.Documents, only: [document_pill: 1]
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import FirmowidWeb.Infrastructure.Components.SignatureCheck, only: [signature_check: 1]
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [guard_upload_progress: 2]
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Invalid
  alias Ash.Error.Query.NotFound
  alias Firmowid.Core
  alias Firmowid.Delegations
  alias Firmowid.Delegations.CommandUpload
  alias Firmowid.Delegations.Settlement
  alias Firmowid.Finances
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Payroll
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Delegations.Utilities.SettlementDocument
  alias FirmowidWeb.Infrastructure.Components.SignatureCheck
  alias FirmowidWeb.Infrastructure.Utilities.ElectronicSignature
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Components.DelegationOrderPdf
  alias FirmowidWeb.Management.Utilities.Navigation

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @impl true
  def mount(_params, _session, socket) do
    [sign_before, sign_after] =
      split_sentence(gettext("Sign the document %{link}", link: "__LINK__"))

    [drop_before, drop_after] =
      split_sentence(gettext("Drag a file here or %{link}", link: "__LINK__"))

    {:ok,
     socket
     |> assign(:generated_advance_amount, nil)
     |> assign(:generated_billing_month, nil)
     |> assign(:current_advance_amount, Money.new(:PLN, 0))
     |> assign(command_upload_error: nil, signature_check: nil)
     |> assign(sign_before: sign_before, sign_after: sign_after)
     |> assign(drop_before: drop_before, drop_after: drop_after)
     |> allow_upload(:signed_command,
       accept: ~w(.pdf),
       max_entries: 1,
       max_file_size: CommandUpload.max_input_size(),
       auto_upload: true,
       progress: guard_upload_progress(&check_signed_command/3, :ash_scope)
     )}
  end

  @impl true
  def handle_params(%{"id" => employee_id, "reference" => reference}, _uri, socket) do
    scope = socket.assigns.ash_scope

    case find_member(employee_id, scope) do
      nil ->
        {:noreply, push_navigate(socket, to: Navigation.employees_path(:index))}

      member ->
        member = Ash.load!(member, [:display_name, avatar_blob: [:url]], scope: scope)
        member_id = member.id
        {:ok, employment_contract} = Payroll.load_current_contract(member_id, scope: scope)

        delegation =
          case Delegations.get_delegation_by_reference(reference,
                 scope: scope,
                 load: [:order_editable?],
                 not_found_error?: false
               ) do
            # A cancelled trip has no order left to sign.
            {:ok, %{member_id: ^member_id, status: status} = delegation} when status != :cancelled ->
              delegation

            _ ->
              nil
          end

        if delegation do
          document = settlement_document(delegation, scope)

          {:noreply,
           socket
           |> assign(:member, member)
           |> assign(:employment_contract, employment_contract)
           |> assign(:delegation, delegation)
           |> assign(:command_form, command_form(false, delegation.advance_amount))
           |> assign(:current_advance_amount, delegation.advance_amount)
           |> assign(:billing_month, delegation.billing_month)
           |> assign(:document, document)
           |> assign(:transfers, transfers(document, scope))
           |> assign(:return_form, to_form(%{"reason" => ""}, as: :settlement_return))
           |> assign(:page_title, page_title(document))}
        else
          {:noreply, push_navigate(socket, to: Navigation.employee_path(member.id))}
        end
    end
  end

  @impl true
  def handle_event("toggle-advance", %{"delegation_command" => params}, socket) do
    advance_amount = advance_amount(params)

    {:noreply,
     socket
     |> assign(
       :command_form,
       command_form(params["advance"] == "true", advance_amount)
     )
     |> assign(:current_advance_amount, advance_amount)}
  end

  @impl true
  def handle_event("generate", %{"delegation_command" => params}, socket) do
    advance_amount = advance_amount(params)

    case Delegations.prepare_delegation_command(
           socket.assigns.delegation.id,
           %{advance_amount: advance_amount},
           scope: socket.assigns.ash_scope,
           load: [:order_editable?]
         ) do
      {:ok, delegation} ->
        {:noreply,
         socket
         |> assign(:delegation, delegation)
         |> assign(:generated_advance_amount, advance_amount)
         |> assign(:generated_billing_month, delegation.billing_month)
         |> assign(:current_advance_amount, advance_amount)
         |> assign(:command_form, command_form(params["advance"] == "true", advance_amount))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not generate the order."))}
    end
  end

  @impl true
  def handle_event("change-month", %{"month" => month}, socket) do
    case Date.from_iso8601(month) do
      {:ok, billing_month} ->
        case Delegations.update_delegation_billing_month(
               socket.assigns.delegation.id,
               %{billing_month: billing_month},
               scope: socket.assigns.ash_scope,
               load: [:order_editable?]
             ) do
          {:ok, delegation} ->
            {:noreply,
             socket
             |> assign(:delegation, delegation)
             |> assign(:billing_month, delegation.billing_month)}

          {:error, _error} ->
            {:noreply, put_flash(socket, :error, gettext("Could not change the billing month."))}
        end

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("Invalid billing month."))}
    end
  end

  def handle_event("validate-upload", _params, socket),
    do: {:noreply, socket |> assign(:command_upload_error, nil) |> SignatureCheck.forget_replaced(:signed_command)}

  def handle_event("cancel-upload", %{"ref" => ref}, socket) do
    {:noreply,
     socket
     |> cancel_upload(:signed_command, ref)
     |> assign(command_upload_error: nil, signature_check: nil)}
  end

  def handle_event("approve", _params, socket) do
    scope = socket.assigns.ash_scope

    result =
      consume_uploaded_entries(socket, :signed_command, fn %{path: path}, entry ->
        case Delegations.approve_delegation(
               socket.assigns.delegation.id,
               %{
                 advance_amount: socket.assigns.delegation.advance_amount,
                 signed_command_filename: entry.client_name,
                 upload_path: path,
                 content_type: entry.client_type,
                 updated_at: socket.assigns.delegation.updated_at
               },
               scope: scope
             ) do
          {:ok, delegation} -> {:ok, {:ok, delegation}}
          {:error, error} -> {:postpone, {:error, error}}
        end
      end)

    case result do
      [{:ok, _delegation}] ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("The business trip has been approved successfully!"))
         |> push_navigate(to: Navigation.employee_delegations_path(socket.assigns.member.id))}

      # The order was corrected after it was generated, so reload it to generate and sign it again.
      [{:error, %Invalid{errors: [%NotFound{}]}}] ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext("The business trip order has changed since it was generated. Generate and sign it again.")
         )
         |> push_navigate(
           to: ~p"/zarzadzanie/pracownicy/#{socket.assigns.member.id}/delegacje/#{socket.assigns.delegation.reference}"
         )}

      [{:error, %Invalid{errors: errors}}] ->
        message =
          Enum.find_value(errors, fn
            %{field: :upload_path, message: message} when is_binary(message) ->
              Gettext.gettext(Firmowid.Gettext, message)

            _error ->
              nil
          end)

        {:noreply,
         assign(
           socket,
           :command_upload_error,
           message || gettext("Could not approve the business trip.")
         )}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Could not approve the business trip."))}
    end
  end

  def handle_event("reject", _params, socket) do
    case Delegations.cancel_delegation(socket.assigns.delegation.id,
           scope: socket.assigns.ash_scope
         ) do
      {:ok, _delegation} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("The business trip has been rejected."))
         |> push_navigate(to: Navigation.employee_delegations_path(socket.assigns.member.id))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not reject the business trip."))}
    end
  end

  def handle_event("accept-settlement", _params, socket) do
    case Delegations.accept_settlement(
           socket.assigns.delegation.id,
           %{submitted_at: socket.assigns.delegation.submitted_at},
           scope: socket.assigns.ash_scope
         ) do
      {:ok, _delegation} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("The settlement has been approved."))
         |> push_navigate(to: Navigation.employee_delegations_path(socket.assigns.member.id))}

      # The employee has submitted the settlement again, so reload the page with the new one.
      {:error, %Invalid{errors: [%NotFound{}]}} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext("The employee has sent a new signed settlement. Review it before approving.")
         )
         |> push_navigate(
           to: ~p"/zarzadzanie/pracownicy/#{socket.assigns.member.id}/delegacje/#{socket.assigns.delegation.reference}"
         )}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not approve the settlement."))}
    end
  end

  def handle_event("return-settlement", %{"settlement_return" => %{"reason" => reason}}, socket) do
    if String.trim(reason) == "" do
      {:noreply, put_flash(socket, :error, gettext("Write what the employee should correct."))}
    else
      return_settlement(socket, reason)
    end
  end

  @impl true
  def render(%{delegation: %{status: status, signed_settlement_blob_id: blob_id}} = assigns)
      when status in [:submitted, :complete] and not is_nil(blob_id) do
    ~H"""
    <main class="w-full px-4 py-6">
      <.back navigate={Navigation.employee_delegations_path(@member.id)} class="justify-self-start">
        {gettext("Employee's business trips")}
      </.back>

      <div class="mt-10 flex max-w-[1120px] flex-wrap items-end justify-between gap-4">
        <div>
          <small class="block text-grey-600">{@delegation.title}</small>
          <h1 class="mt-1 role-subpage-title">{gettext("Business trip settlement")}</h1>
        </div>
        <.link
          kind="button"
          variant="tertiary"
          size="small"
          redirect={Navigation.employee_delegation_archive_path(@member.id, @delegation.reference)}
          download
        >
          {gettext("Download all documents (ZIP)")}
        </.link>
      </div>
      <p
        :if={@delegation.status == :submitted}
        class="mt-4 max-w-2xl role-lead text-balance text-grey-700"
      >
        {gettext(
          "The employee has sent the signed settlement. Check the document and proof of expenses, then approve the settlement or return it for correction."
        )}
      </p>
      <p
        :if={@delegation.status == :complete}
        class="mt-4 max-w-2xl role-lead text-balance text-grey-700"
      >
        {gettext("The settlement has been approved.")}
      </p>

      <div class="mt-10 grid min-w-0 grid-cols-1 items-start gap-10 lg:grid-cols-[minmax(0,680px)_minmax(0,400px)]">
        <section
          class="min-w-0 rounded-lg bg-grey-200 p-4 sm:p-6"
          aria-label={gettext("Signed settlement preview")}
        >
          <p class="mb-4 truncate role-body">
            {@document.delegation.signed_settlement_blob.original_filename}
          </p>
          <div
            id={"signed-settlement-preview-#{@document.delegation.signed_settlement_blob_id}"}
            phx-update="ignore"
            phx-hook="PDFViewer"
            data-pdf-url={@document.delegation.signed_settlement_blob.url}
            class="space-y-4 [&_canvas]:block [&_canvas]:h-auto! [&_canvas]:max-w-full [&_canvas]:bg-white [&_canvas]:shadow-card"
          >
            <p class="p-8 text-center role-body text-grey-700">{gettext("Loading document...")}</p>
          </div>
        </section>

        <aside class="min-w-0 lg:sticky lg:top-6">
          <dl class="grid grid-cols-[auto_1fr] gap-x-6 gap-y-4">
            <.detail_row label={gettext("Full name")}>
              {@member.display_name}
            </.detail_row>
            <.detail_row label={gettext("Departure date")}>
              <.date_range start_date={@delegation.start_date} end_date={@delegation.end_date} />
            </.detail_row>
            <.detail_row label={gettext("Purpose of the trip")}>{@delegation.purpose}</.detail_row>
            <.detail_row label={gettext("Settlement number")}>
              {@delegation.settlement_sequence}/{@delegation.settlement_year}
            </.detail_row>
          </dl>

          <.link
            kind="button"
            variant="outline"
            size="small"
            external={@document.delegation.signed_settlement_blob.url}
            target="_blank"
            rel="noopener noreferrer"
            class="mt-6 flex w-fit max-w-full"
          >
            <Lucideicons.file_down class="size-4 shrink-0 text-grey-900" />
            <span class="truncate">{gettext("Download the signed settlement")}</span>
          </.link>

          <.settlement_summary document={@document}>
            <div class="mt-5 border-t border-grey-100 pt-5">
              <h3 class="role-subsection">{gettext("Proof of expenses")}</h3>
              <p :if={@document.attachments == []} class="mt-3 text-sm role-secondary">
                {gettext("No attached documents.")}
              </p>
              <div :if={@document.attachments != []} class="mt-3 flex flex-wrap gap-2">
                <.document_pill
                  :for={blob <- @document.attachments}
                  filename={blob.original_filename}
                  url={blob.url}
                />
              </div>
            </div>
            <%!-- TODO(design-review): now the transfers close the summary card; alternative: their own card. --%>
            <div
              :if={@transfers != []}
              id="delegation-transfers"
              class="mt-5 border-t border-grey-100 pt-5"
            >
              <h3 class="role-subsection">{pgettext("business trip transfer", "Transfers")}</h3>
              <dl class="mt-3 space-y-3 text-sm">
                <div :for={{kind, transaction} <- @transfers} class="flex justify-between gap-4">
                  <dt>{transfer_label(kind)}</dt>
                  <dd :if={transaction}>
                    <.link
                      kind="text"
                      size="small"
                      navigate={InvoicingNavigation.transaction_show_path(transaction, nil)}
                    >
                      {TimeFormatter.format_date(transaction.booking_date)} · {Money.abs(
                        transaction.amount
                      )}
                    </.link>
                  </dd>
                  <dd :if={!transaction} class="role-secondary">
                    {pgettext("business trip transfer", "Not matched yet")}
                  </dd>
                </div>
              </dl>
            </div>
          </.settlement_summary>

          <section
            :if={@delegation.status == :submitted}
            class="mt-6 rounded-lg border border-grey-200 bg-grey-50 p-5"
            aria-label={gettext("Decision")}
          >
            <.button
              type="button"
              variant="primary"
              accent="teal"
              class="w-full"
              phx-click="accept-settlement"
              phx-disable-with={gettext("Approving...")}
            >
              {gettext("Approve the settlement")}
            </.button>
            <.form
              for={@return_form}
              id="settlement-return-form"
              phx-submit="return-settlement"
              class="mt-6 border-t border-grey-200 pt-5"
            >
              <.input
                field={@return_form[:reason]}
                type="textarea"
                label={gettext("What should the employee correct?")}
                required
              />
              <.button
                type="submit"
                variant="tertiary"
                class="mt-3 w-full"
                phx-disable-with={gettext("Returning...")}
              >
                {gettext("Return for correction")}
              </.button>
            </.form>
          </section>
        </aside>
      </div>
    </main>
    """
  end

  def render(assigns) do
    ~H"""
    <main class="w-full px-4 py-6">
      <.back navigate={Navigation.employee_path(@member.id)} class="justify-self-start">
        {gettext("Employee profile")}
      </.back>

      <h1 class="mt-10 role-subpage-title">{gettext("Business trip order")}</h1>

      <div class="mt-10 grid grid-cols-1 items-start gap-10 lg:grid-cols-2">
        <section>
          <p class="max-w-xl role-lead text-balance text-grey-700">
            {gettext(
              "Below you will find the details of the business trip submitted by the employee. Use them to decide whether they are entitled to an advance, then generate the order."
            )}
          </p>

          <dl class="mt-8 grid grid-cols-1 gap-x-8 gap-y-5 lg:grid-cols-[minmax(10rem,auto)_1fr]">
            <.detail_row label={gettext("Full name")}>
              <span class="flex items-center gap-2">
                <.avatar
                  id="delegation-employee-avatar"
                  class="size-6 rounded-full border border-grey-200 bg-grey-100"
                >
                  <.avatar_image
                    :if={@member.avatar_blob}
                    blob={@member.avatar_blob}
                    sizes="24px"
                    alt={@member.display_name}
                  />
                  <.avatar_fallback class="text-xs font-medium text-grey-700">
                    {initial(@member.display_name)}
                  </.avatar_fallback>
                </.avatar>
                {@member.display_name}
              </span>
            </.detail_row>
            <.detail_row label={gettext("Position")}>
              {(@employment_contract && @employment_contract.position) || "—"}
            </.detail_row>
            <.detail_row label={gettext("Departure date")}>
              {DelegationPresentation.format_range(@delegation.start_date, @delegation.end_date)}
            </.detail_row>
            <.detail_row label={gettext("Destination country")}>
              {CountryCodes.country_name(@delegation.destination_country)}
            </.detail_row>
            <.detail_row label={gettext("Purpose of the trip")}>{@delegation.purpose}</.detail_row>
            <.detail_row label={gettext("Estimated amount")}>
              {Money.to_string!(@delegation.expected_cost)}
            </.detail_row>
          </dl>

          <.link
            :if={@delegation.order_editable?}
            kind="button"
            variant="outline"
            size="small"
            navigate={Navigation.employee_delegation_edit_path(@member.id, @delegation.reference)}
            class="mbs-6"
          >
            {gettext("Edit business trip order")}
          </.link>

          <.form
            for={@command_form}
            id="delegation-command-form"
            phx-change="toggle-advance"
            phx-submit="generate"
            class="mt-10"
          >
            <dl class="grid grid-cols-1 items-start gap-x-8 gap-y-5 lg:grid-cols-[minmax(10rem,auto)_1fr]">
              <dt class="role-label">{gettext("Advance")}</dt>
              <dd><.switch field={@command_form[:advance]} color="teal" /></dd>

              <dt class="role-label">{gettext("For the amount")}</dt>
              <dd>
                <div class="grid w-full grid-cols-[8rem_auto] items-center gap-x-2 gap-y-5 lg:w-auto">
                  <.input
                    field={@command_form[:amount]}
                    type="number"
                    min="0"
                    step="0.01"
                    placeholder="0.00"
                    disabled={not @command_form[:advance].value}
                    aria-describedby="delegation-command-currency"
                    input_class="w-32 text-right text-grey-700 placeholder:text-grey-700 disabled:border-grey-400 disabled:text-grey-400 disabled:placeholder:text-grey-300"
                  />
                  <span id="delegation-command-currency" class="text-sm role-secondary">PLN</span>
                  <.button
                    type="submit"
                    variant="primary"
                    accent="teal"
                    size="small"
                    class="col-span-2 w-full"
                    disabled={
                      not command_changed?(
                        @generated_advance_amount,
                        @current_advance_amount,
                        @generated_billing_month,
                        @billing_month
                      )
                    }
                  >
                    {gettext("Generate order")}
                  </.button>
                </div>
              </dd>
            </dl>
          </.form>
        </section>

        <section>
          <div class="grid w-full grid-cols-1 gap-y-2 role-body lg:ml-auto lg:w-fit lg:grid-cols-[auto_1fr] lg:items-center lg:gap-x-6">
            <span class="text-grey-700">{gettext("Billing month")}</span>
            <div class="relative w-57">
              <.month_picker
                id="delegation-billing-month"
                selected_date={Date.to_iso8601(@billing_month)}
                show_on_mobile
                variant="outline"
                size="small"
                class="w-full pr-10"
              />
              <Lucideicons.chevron_down class="pointer-events-none absolute top-1/2 right-3 size-4 -translate-y-1/2 text-grey-700" />
            </div>
          </div>

          <%= if is_nil(@generated_advance_amount) do %>
            <div class="mt-8 flex min-h-96 items-center justify-center rounded-md border border-grey-200 p-8 text-center">
              <p class="role-body text-grey-700">
                {gettext("Generate the order to be able to sign it.")}
              </p>
            </div>
          <% else %>
            <div class="mt-8 min-h-96 rounded-md border border-grey-200 p-8">
              <div class="flex items-center justify-between gap-4">
                <h2 class="role-tile-title text-teal-700">{gettext("Business trip order")}</h2>
                <p class="text-base role-secondary text-grey-400">
                  {if Money.equal?(@delegation.advance_amount, Money.new(:PLN, 0)),
                    do: gettext("No advance"),
                    else:
                      gettext("Advance: %{amount}",
                        amount: DelegationPresentation.format_money(@delegation.advance_amount)
                      )}
                </p>
              </div>
              <ol class="mt-6 list-decimal space-y-3 pl-5 text-sm">
                <li>
                  {gettext("Download the document")}
                  <.link
                    kind="button"
                    variant="outline"
                    size="small"
                    redirect={
                      ~p"/zarzadzanie/pracownicy/#{@member.id}/delegacje/#{@delegation.reference}/pdf"
                    }
                    download
                    class="mt-2 flex w-fit max-w-full sm:mt-0 sm:ml-2 sm:inline-flex"
                  >
                    <Lucideicons.file_text class="size-4 shrink-0 text-grey-900" />
                    <span class="truncate">{DelegationOrderPdf.filename(@member)}</span>
                  </.link>
                </li>
                <li>
                  {@sign_before}
                  <.link
                    kind="unstyled"
                    external={ElectronicSignature.trusted_profile_url()}
                    target="_blank"
                    class="inline-flex items-center gap-1 font-medium whitespace-nowrap text-teal-700"
                  >
                    {gettext("with a Trusted Profile")} <Lucideicons.external_link class="size-4" />
                  </.link>{@sign_after}
                </li>
                <li>{gettext("Upload the signed business trip order.")}</li>
              </ol>
              <form
                id="signed-command-upload"
                phx-change="validate-upload"
                phx-submit="approve"
                class="mt-6"
              >
                <p id="command-upload-hint" class="mbe-3 text-sm role-secondary">
                  {gettext(
                    "PDF, up to 8 MB. For files up to 32 MB, we try lossless compression locally on Firmowid's server. PDFs with electronic signatures are not modified."
                  )}
                </p>
                <.live_file_input
                  upload={@uploads.signed_command}
                  aria-describedby="command-upload-hint"
                  class="sr-only"
                />
                <label
                  :if={@uploads.signed_command.entries == []}
                  for={@uploads.signed_command.ref}
                  phx-drop-target={@uploads.signed_command.ref}
                  class="flex min-h-28 cursor-pointer items-center justify-center rounded-sm border border-dashed border-teal-200 px-4 text-center"
                >
                  <span class="text-teal-700 sm:hidden">{gettext("Choose a file")}</span>
                  <span class="hidden sm:inline">{@drop_before}<span class="text-teal-700">{gettext("choose from your computer")}</span>{@drop_after}</span>
                </label>
                <.file_display
                  :for={entry <- @uploads.signed_command.entries}
                  entry={entry}
                  upload={@uploads.signed_command}
                />
                <.signature_check
                  id="signed-command-signature"
                  result={@signature_check}
                  class="mbs-3"
                />
                <p
                  :for={error <- upload_errors(@uploads.signed_command)}
                  class="mt-2 role-body text-brick-600"
                >
                  {upload_error(error)}
                </p>
                <.alert
                  :if={@command_upload_error}
                  id="command-upload-error"
                  tone="danger"
                  class="mbs-3"
                >
                  {@command_upload_error}
                </.alert>
                <div class="mt-5 flex gap-3">
                  <.button
                    type="button"
                    variant="tertiary"
                    phx-click="reject"
                    data-confirm={
                      gettext("Reject this business trip? The employee will see it as cancelled.")
                    }
                    class="w-[170px]"
                  >
                    {gettext("Reject")}
                  </.button>
                  <.button
                    type="submit"
                    variant="primary"
                    accent="teal"
                    disabled={
                      @uploads.signed_command.entries == [] or
                        upload_errors(@uploads.signed_command) != [] or
                        Enum.any?(@uploads.signed_command.entries, &(!&1.valid?)) or
                        is_nil(@signature_check) or match?({:error, _reason}, @signature_check)
                    }
                    phx-disable-with={gettext("Preparing the file...")}
                    class="w-[170px]"
                  >
                    {gettext("Send")}
                  </.button>
                </div>
              </form>
            </div>
          <% end %>
        </section>
      </div>
    </main>
    """
  end

  # The file stays uploaded for approval; postponing keeps it after the check reads it.
  defp check_signed_command(:signed_command, %{done?: true} = entry, socket) do
    result =
      consume_uploaded_entry(socket, entry, fn %{path: path} ->
        {:postpone, SignatureCheck.check(path)}
      end)

    {:noreply, assign(socket, :signature_check, result)}
  end

  defp check_signed_command(:signed_command, _entry, socket), do: {:noreply, assign(socket, :signature_check, nil)}

  # Links sent before the screens moved to membership ids still carry the account id.
  defp find_member(id, scope) do
    Core.get_member!(id, scope: scope, not_found_error?: false) ||
      case Core.get_org_user!(%{id: id}, scope: scope, load: [:member], not_found_error?: false) do
        nil -> nil
        user -> user.member
      end
  end

  defp return_settlement(socket, reason) do
    case Delegations.return_settlement(
           socket.assigns.delegation.id,
           %{settlement_return_reason: reason},
           scope: socket.assigns.ash_scope
         ) do
      {:ok, _delegation} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("The settlement has been returned to the employee for correction.")
         )
         |> push_navigate(to: Navigation.employee_delegations_path(socket.assigns.member.id))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not return the settlement."))}
    end
  end

  defp settlement_document(%{status: status, signed_settlement_blob_id: blob_id} = delegation, scope)
       when status in [:submitted, :complete] and not is_nil(blob_id) do
    delegation
    |> Ash.load!(
      [
        signed_settlement_blob: [:url],
        expenses: [blob: [:url], statement_blob: [:url], related_blobs: [:url]]
      ],
      scope: scope
    )
    |> SettlementDocument.build(nil, nil)
  end

  defp settlement_document(_delegation, _scope), do: nil

  # The transfers the trip calls for, each with the bank transaction matched to it. One matched before
  # a returned settlement changed the amounts stays listed.
  defp transfers(nil, _scope), do: []

  defp transfers(%{delegation: delegation}, scope) do
    matched =
      %{delegation_id: delegation.id}
      |> Finances.list_transactions!(scope: scope)
      |> Map.new(&{&1.delegation_payment, &1})

    expected = Enum.map(Settlement.payments(delegation), & &1.kind)

    for kind <- [:advance, :settlement],
        kind in expected or is_map_key(matched, kind),
        do: {kind, matched[kind]}
  end

  defp transfer_label(:advance), do: gettext("Advance")
  defp transfer_label(:settlement), do: pgettext("business trip transfer", "Settlement")

  defp page_title(nil), do: gettext("Business trip order")
  defp page_title(_document), do: gettext("Business trip settlement")

  defp command_form(advance?, amount) do
    to_form(%{"advance" => advance?, "amount" => Money.to_decimal(amount)},
      as: :delegation_command
    )
  end

  defp advance_amount(%{"advance" => "true", "amount" => amount}) do
    case Decimal.parse(amount) do
      {decimal, ""} -> Money.new(:PLN, decimal)
      _ -> Money.new(:PLN, 0)
    end
  end

  defp advance_amount(_params), do: Money.new(:PLN, 0)

  defp command_changed?(nil, _advance_amount, _generated_billing_month, _billing_month), do: true

  defp command_changed?(generated_advance_amount, advance_amount, generated_billing_month, billing_month) do
    not Money.equal?(generated_advance_amount, advance_amount) or
      generated_billing_month != billing_month
  end

  defp upload_error(:too_large),
    do: gettext("Choose a PDF up to 32 MB for automatic compression. The saved order must fit within 8 MB.")

  defp upload_error(:too_many_files), do: gettext("You can add only one file.")

  defp upload_error(:not_accepted),
    do: gettext("Upload a PDF file. Other scan formats are not supported for signed orders.")

  attr :entry, :map, required: true
  attr :upload, :map, required: true

  defp file_display(assigns) do
    ~H"""
    <div
      phx-drop-target={@upload.ref}
      class="flex min-h-28 items-center justify-between rounded-sm bg-teal-100 px-4"
    >
      <span class="flex min-w-0 items-center gap-2 role-body">
        <Lucideicons.file_text class="size-5 shrink-0" />
        <span class="truncate">{@entry.client_name}</span>
      </span>
      <.button
        type="button"
        variant="unstyled"
        phx-click="cancel-upload"
        phx-value-ref={@entry.ref}
        class="ml-3 flex size-8 shrink-0 items-center justify-center text-teal-500 transition hover:text-teal-700"
        aria-label={gettext("Remove the signed order")}
      >
        <Lucideicons.x class="size-5" />
      </.button>
    </div>
    <p :for={error <- upload_errors(@upload, @entry)} class="mt-2 role-body text-brick-600">
      {upload_error(error)}
    </p>
    """
  end

  defp initial(name), do: name |> String.trim() |> String.first() |> String.upcase()

  # Splits a translated sentence around the marker that stands for its inline link.
  defp split_sentence(sentence), do: String.split(sentence, "__LINK__", parts: 2)
end
