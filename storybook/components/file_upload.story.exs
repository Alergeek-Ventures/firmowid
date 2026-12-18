defmodule Storybook.Components.FileUpload do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # What allow_upload/3 gives before a file is chosen; the chosen files come with the upload, so
  # they are no prop. The other variations share the page with the default, so each gets its own
  # upload ref, the file input's id.
  defp upload(ref, extra \\ ""),
    do: {:eval, ~s|%Phoenix.LiveView.UploadConfig{name: :faktura, ref: "#{ref}", accept: ".pdf", max_entries: 1#{extra}}|}

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.file_upload/1

  def attributes, do: [%Attr{id: :prompt, type: :string}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{
          upload: upload("faktura-upload"),
          prompt: "Przeciągnij fakturę w PDF albo kliknij, aby ją wybrać"
        }
      },
      %Variation{
        id: :chosen,
        description: "Z wybranym plikiem",
        attributes: %{
          upload:
            upload(
              "faktura-upload-chosen",
              ~s(, entries: [%Phoenix.LiveView.UploadEntry{ref: "0", upload_ref: "faktura-upload-chosen", client_name: "FV_2026_12_014.pdf"}])
            ),
          prompt: "Przeciągnij fakturę w PDF albo kliknij, aby ją wybrać"
        }
      }
    ]
  end
end
