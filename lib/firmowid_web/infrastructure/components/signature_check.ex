defmodule FirmowidWeb.Infrastructure.Components.SignatureCheck do
  @moduledoc """
  Shows what the electronic signature check found in an uploaded document, before the
  person sends it.
  """

  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.Alert

  alias Firmowid.Blobs.PdfSignature
  alias Phoenix.LiveView.Socket

  @doc """
  Checks the uploaded file at `path`. Files that are not PDFs, such as photos of a
  paper document, count as unsigned. An error result means the file must not be sent.
  """
  @spec check(String.t()) ::
          {:ok, [PdfSignature.signature()]}
          | {:error, :invalid_signature | :modified_after_signing}
          | :unreadable
  def check(path) do
    with true <- PdfSignature.pdf?(path),
         {:error, :unreadable} <- PdfSignature.verify(path) do
      :unreadable
    else
      false -> {:ok, []}
      result -> result
    end
  end

  @doc """
  Clears the check result in the `signature_check` assign when the `upload` no longer
  holds only the finished file it was made for, such as after another file replaced it.
  """
  @spec forget_replaced(Socket.t(), atom()) :: Socket.t()
  def forget_replaced(socket, upload) do
    if Enum.all?(socket.assigns.uploads[upload].entries, & &1.done?),
      do: socket,
      else: Phoenix.Component.assign(socket, :signature_check, nil)
  end

  @doc "Renders the result of `check/1`; nothing while there is no result."
  attr :id, :string, required: true
  attr :result, :any, required: true
  attr :class, :any, default: nil

  @spec signature_check(map()) :: Phoenix.LiveView.Rendered.t()
  def signature_check(%{result: nil} = assigns), do: ~H""

  def signature_check(%{result: :unreadable} = assigns) do
    ~H"""
    <.alert id={@id} class={@class}>
      {gettext("We could not check the electronic signature in this file.")}
    </.alert>
    """
  end

  def signature_check(%{result: {:error, reason}} = assigns) do
    assigns =
      assign(
        assigns,
        :message,
        Gettext.gettext(Firmowid.Gettext, PdfSignature.error_message(reason))
      )

    ~H"""
    <.alert id={@id} tone="danger" class={@class}>{@message}</.alert>
    """
  end

  def signature_check(%{result: {:ok, []}} = assigns) do
    ~H"""
    <.alert id={@id} class={@class}>
      {gettext(
        "This file has no electronic signature. Send it only if you signed the document by hand."
      )}
    </.alert>
    """
  end

  def signature_check(%{result: {:ok, signatures}} = assigns) do
    assigns = assign(assigns, :signatures, signatures)

    ~H"""
    <.alert
      id={@id}
      tone={
        if(Enum.all?(@signatures, &(&1.kind == :trusted_profile)), do: "success", else: "neutral")
      }
      class={@class}
    >
      <p :for={signature <- @signatures}>{description(signature)}</p>
    </.alert>
    """
  end

  defp description(%{kind: :trusted_profile} = signature) do
    gettext("Signed with a Trusted Profile by %{name} on %{date}.",
      name: signature.signer_name || gettext("an unknown person"),
      date: signed_at(signature.signed_at)
    )
  end

  defp description(%{kind: :unverified} = signature) do
    gettext(
      "Electronic signature of %{name} from %{date}. We did not verify who signed it.",
      name: signature.signer_name || gettext("an unknown person"),
      date: signed_at(signature.signed_at)
    )
  end

  defp description(%{kind: :unchecked}), do: gettext("This file has an electronic signature we could not check.")

  defp signed_at(nil), do: gettext("an unknown date")

  defp signed_at(%DateTime{} = moment) do
    moment
    |> DateTime.shift_zone!("Europe/Warsaw")
    |> Cldr.DateTime.to_string!(Firmowid.Cldr, format: :short)
  end
end
