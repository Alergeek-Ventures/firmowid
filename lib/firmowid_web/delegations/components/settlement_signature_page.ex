defmodule FirmowidWeb.Delegations.Components.SettlementSignaturePage do
  @moduledoc "Employee signature and submission step for a prepared delegation settlement."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Delegations.Components.Delegation
  import FirmowidWeb.Infrastructure.Components.SignatureCheck, only: [signature_check: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Delegations.Utilities.Navigation
  alias FirmowidWeb.Delegations.Utilities.SettlementDocument
  alias FirmowidWeb.Infrastructure.Utilities.ElectronicSignature

  @doc "Renders the responsive signature, upload, preview, and submission screen."
  @spec settlement_signature_page(map()) :: Phoenix.LiveView.Rendered.t()
  def settlement_signature_page(assigns) do
    [sign_before, sign_after] =
      "Sign the document %{link}"
      |> gettext(link: "__LINK__")
      |> String.split("__LINK__", parts: 2)

    assigns =
      assigns
      |> assign(sign_before: sign_before, sign_after: sign_after)
      |> assign(:pdf_filename, SettlementDocument.filename(assigns.delegation))
      |> assign(:pdf_url, Navigation.settlement_download_path(assigns.delegation.reference))
      |> assign(:entry, List.first(assigns.uploads.signed_settlement.entries))

    ~H"""
    <main class="mx-auto w-full max-w-280 px-4 py-8 sm:px-6">
      <.back navigate={~p"/ustawienia/profil"} />
      <header class="mt-8">
        <div class="flex flex-col justify-between gap-4 lg:flex-row lg:items-start">
          <div>
            <small class="text-grey-600">{gettext("Purpose:")}
            <span class="text-grey-700">{@delegation.purpose}</span></small>
            <h1 class="mt-1 text-2xl font-medium">{gettext("Business trip settlement")}</h1>
          </div>
          <dl class="flex flex-wrap gap-4 text-sm text-grey-600">
            <div>
              <dt class="inline">{gettext("Dates:")}</dt>

              <dd class="inline text-grey-700">
                <.date_range start_date={@delegation.start_date} end_date={@delegation.end_date} />
              </dd>
            </div>
            <div>
              <dt class="inline">{gettext("Advance:")}</dt>

              <dd class="inline text-grey-700">{Money.to_string!(@delegation.advance_amount)}</dd>
            </div>
          </dl>
        </div>
        <p class="mt-4 max-w-2xl text-grey-700">
          {gettext(
            "Check the generated document. Sign it with a Trusted Profile, upload the signed file and send the settlement to your employer."
          )}
        </p>
      </header>

      <div class="mt-10 grid min-w-0 items-start gap-10 lg:grid-cols-[minmax(0,680px)_minmax(0,400px)]">
        <section
          class="min-w-0 rounded-lg bg-grey-200 p-4 sm:p-6"
          aria-label={gettext("Settlement preview")}
        >
          <div class="mb-4 flex flex-wrap items-center gap-2 text-sm">
            <strong class="truncate">{@pdf_filename}</strong><span class="text-grey-600">· {ngettext(
              "%{count} page",
              "%{count} pages",
              2
            )}</span>
          </div>
          <div
            id="settlement-pdf-preview"
            phx-update="ignore"
            phx-hook="PDFViewer"
            data-pdf-url={@pdf_url}
            class="space-y-4 [&_canvas]:block [&_canvas]:h-auto! [&_canvas]:max-w-full [&_canvas]:bg-white [&_canvas]:shadow-card"
          />
        </section>

        <aside class="min-w-0 space-y-6 lg:sticky lg:top-6">
          <form
            id="signed-settlement-form"
            phx-change="validate-signed-settlement"
            phx-submit="submit-for-review"
          >
            <section class="rounded-lg border border-grey-200 bg-grey-50 p-6">
              <h2 class="font-medium text-teal-700">{gettext("Sign and send")}</h2>
              <ol class="mt-5 list-decimal space-y-4 pl-5 text-sm text-grey-700">
                <li>
                  <span>{gettext("Download the document")}</span>
                  <.link
                    kind="unstyled"
                    redirect={@pdf_url}
                    download
                    class="mt-2 flex max-w-full items-center gap-2 rounded-md border border-grey-200 px-2 py-1.5 font-medium text-grey-900"
                  >
                    <Lucideicons.file_down class="size-4 shrink-0" /><span class="truncate">{@pdf_filename}</span>
                  </.link>
                </li>
                <li>
                  {@sign_before}
                  <.link
                    kind="unstyled"
                    external={ElectronicSignature.trusted_profile_url()}
                    class="inline-flex items-center gap-1 font-medium text-teal-700"
                  >
                    {gettext("with a Trusted Profile")} <Lucideicons.external_link class="size-4" />
                  </.link>{@sign_after}
                </li>
                <li>{gettext("Upload the signed business trip settlement.")}</li>
              </ol>

              <div :if={is_nil(@entry)} class="mt-5">
                <label
                  for={@uploads.signed_settlement.ref}
                  phx-drop-target={@uploads.signed_settlement.ref}
                  class="flex cursor-pointer flex-wrap items-center justify-between gap-3 rounded-lg border border-dashed border-grey-200 bg-grey-100 px-4 py-6 text-sm text-grey-700 transition-colors hover:border-teal-500"
                >
                  <span>{gettext("Drag or choose a file.")}</span>
                  <span class="rounded-md bg-grey-200 px-2 py-1.5 font-medium text-grey-900">{gettext(
                    "Choose a file"
                  )}</span>
                </label>
              </div>

              <.live_file_input upload={@uploads.signed_settlement} class="sr-only" />

              <div :if={@entry} class="mt-5">
                <div class="flex items-center gap-3 rounded-lg bg-teal-100 px-4 py-3 text-sm text-teal-700">
                  <Lucideicons.file_text class="size-4 shrink-0" />
                  <span class="min-w-0 flex-1 truncate" title={@entry.client_name}>{@entry.client_name}</span>
                  <span :if={!@entry.done?} class="text-xs">{@entry.progress}%</span>
                  <.button
                    type="button"
                    variant="unstyled"
                    phx-click="cancel-signed-settlement"
                    phx-value-ref={@entry.ref}
                    aria-label={gettext("Remove %{name}", name: @entry.client_name)}
                    class="rounded p-1 hover:bg-teal-200"
                  >
                    <Lucideicons.x class="size-4" />
                  </.button>
                </div>
                <progress
                  :if={!@entry.done?}
                  value={@entry.progress}
                  max="100"
                  class="mt-2 h-1 w-full"
                >{@entry.progress}%</progress>
                <.signature_check
                  id="signed-settlement-signature"
                  result={@signature_check}
                  class="mt-3"
                />
              </div>

              <p
                :for={error <- upload_errors(@uploads.signed_settlement)}
                class="mt-2 text-sm text-brick-600"
              >
                {upload_error(error)}
              </p>
              <p
                :for={
                  error <- if(@entry, do: upload_errors(@uploads.signed_settlement, @entry), else: [])
                }
                class="mt-2 text-sm text-brick-600"
              >
                {upload_error(error)}
              </p>
            </section>

            <.settlement_summary document={@document}>
              <p class="mt-5 text-xs text-grey-600">
                {ngettext(
                  "We will send %{count} attachment with the settlement (%{categories}).",
                  "We will send %{count} attachments with the settlement (%{categories}).",
                  length(@document.attachments),
                  categories: attachment_categories(@document.attachments)
                )}
              </p>
            </.settlement_summary>

            <div class="mt-6 grid grid-cols-2 gap-4">
              <.button
                type="button"
                variant="tertiary"
                size="big"
                phx-click="edit-settlement"
              >{gettext("Edit document")}</.button>
              <.button
                type="submit"
                variant="primary"
                accent="teal"
                size="big"
                disabled={
                  is_nil(@entry) or !@entry.done? or @submitting? or is_nil(@signature_check) or
                    match?({:error, _reason}, @signature_check)
                }
                phx-disable-with={gettext("Sending...")}
              >{gettext("Send")}</.button>
            </div>
          </form>
        </aside>
      </div>
    </main>
    """
  end

  defp upload_error(:not_accepted), do: gettext("Choose a PDF file.")
  defp upload_error(:too_large), do: gettext("The file is too large (max 10 MB).")
  defp upload_error(:too_many_files), do: gettext("You can add only one file.")
  defp upload_error(_error), do: gettext("Could not upload the file.")

  defp attachment_categories([]), do: pgettext("settlement attachments", "no additional documents")

  defp attachment_categories(attachments) do
    attachments
    |> Enum.map(&category/1)
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp category(%{original_filename: filename}) do
    filename = String.downcase(filename || "")

    cond do
      String.contains?(filename, "bilet") ->
        pgettext("settlement attachments", "tickets")

      String.contains?(filename, "wyci") ->
        pgettext("settlement attachments", "bank statement")

      String.contains?(filename, "polis") ->
        pgettext("settlement attachments", "insurance policy")

      true ->
        pgettext("settlement attachments", "invoices and receipts")
    end
  end
end
