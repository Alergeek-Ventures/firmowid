defmodule Firmowid.Core.Services.SupportAttachments do
  @moduledoc """
  Files a member adds to a support request: a screenshot of the page or a file of their
  own. They stay in Firmowid's storage under the organization's prefix, so deleting the
  organization deletes them, and the ticket's private note links them through an admin
  page instead of handing them to PostHog.
  """

  alias Firmowid.S3Client

  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  # The browser opens these from the storage's own address; any other file is downloaded, so
  # a file the member named and typed as they liked cannot run as a page there. The storage
  # serves a file with the type its extension suggests, so the link says how to serve it.
  @shown_types ~w(image/png image/jpeg image/webp image/gif application/pdf)
  @link_lifetime_seconds 300

  @doc """
  Stores an uploaded file for a support request and returns its storage key.
  """
  @spec store!(String.t(), Path.t(), String.t()) :: String.t()
  def store!(organization_id, path, filename) do
    filename = safe_filename(filename)
    key = key(organization_id, Ecto.UUID.generate(), filename)
    %Req.Response{status: 200} = S3Client.upload_file!(path, key)
    key
  end

  @doc """
  A link to an attachment that expires in minutes.
  """
  @spec presigned_url(String.t()) :: {:ok, String.t()} | {:error, Exception.t()}
  def presigned_url(key) do
    {_organization_id, _id, filename} = parts(key)
    content_type = MIME.from_path(filename)

    response =
      if content_type in @shown_types,
        do: [content_type: content_type, content_disposition: "inline"],
        else: [content_type: "application/octet-stream", content_disposition: "attachment"]

    S3Client.presigned_get_url(key, expires_in: @link_lifetime_seconds, response: response)
  end

  @doc """
  The storage key of an attachment, or `:error` when the parts cannot name one.
  """
  @spec key_from(String.t(), String.t(), String.t()) :: {:ok, String.t()} | :error
  def key_from(organization_id, id, filename) do
    if organization_id =~ @uuid and id =~ @uuid and filename == safe_filename(filename),
      do: {:ok, key(organization_id, id, filename)},
      else: :error
  end

  @doc """
  The parts of a storage key `store!/4` returned: organization, attachment id and file name.
  """
  @spec parts(String.t()) :: {String.t(), String.t(), String.t()}
  def parts(key) do
    [organization_id, "zgloszenia", id, filename] = String.split(key, "/")
    {organization_id, id, filename}
  end

  defp key(organization_id, id, filename), do: "#{organization_id}/zgloszenia/#{id}/#{filename}"

  # The name becomes one segment of the key, of the storage's address and of the admin link, so
  # it keeps only ASCII letters without their accents, digits, dots, dashes and underscores, and
  # a long one is shortened before its extension. A safe name stays the same when made safe
  # again, which `key_from/3` relies on.
  defp safe_filename(filename) do
    safe =
      filename
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.replace(~r/[^A-Za-z0-9._-]+/, "_")

    extension = safe |> Path.extname() |> String.slice(0, 10)

    stem =
      safe
      |> Path.rootname(Path.extname(safe))
      |> String.slice(0, 80)
      |> String.replace(~r/\A[._]+|_+\z/, "")

    if(stem == "", do: "plik", else: stem) <> extension
  end
end
