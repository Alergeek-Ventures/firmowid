defmodule Storybook.Components.UploadErrorMessages do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # The upload as allow_upload/3 leaves it after the user chose a file of a type it refuses.
  @upload {:eval,
           ~s|%Phoenix.LiveView.UploadConfig{name: :dokument, ref: "dokument-upload", accept: ~w(.pdf .doc .docx), entries: [%Phoenix.LiveView.UploadEntry{ref: "0", upload_ref: "dokument-upload", client_name: "skan_umowy.png"}], errors: [{"0", :not_accepted}]}|}

  def function, do: &FirmowidUI.Components.UploadErrors.upload_error_messages/1

  def attributes, do: [%Attr{id: :not_accepted, type: :string}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{upload: @upload, not_accepted: "Dozwolone są tylko pliki PDF, DOC i DOCX."}
      }
    ]
  end
end
