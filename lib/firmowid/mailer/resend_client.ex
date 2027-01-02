defmodule Firmowid.Mailer.ResendClient do
  @moduledoc """
  Sends the requests of `Swoosh.Adapters.Resend` with an email's own headers as Resend takes them:
  an object of names and values (https://resend.com/docs/dashboard/emails/custom-headers). Swoosh
  1.32 writes them as a list of `name` and `value` pairs, which the API does not describe. Without
  this the unsubscribe headers of the news email could be lost, or the email refused.

  Once Swoosh sends the object itself, `config/prod.exs` can go back to `Swoosh.ApiClient.Req`.
  """

  @behaviour Swoosh.ApiClient

  alias Swoosh.ApiClient.Req

  @impl Swoosh.ApiClient
  def init, do: Req.init()

  @impl Swoosh.ApiClient
  def post(url, headers, body, email), do: Req.post(url, headers, with_header_object(body), email)

  defp with_header_object(body) do
    case Jason.decode!(body) do
      %{"headers" => [_ | _] = pairs} = params ->
        Jason.encode!(%{params | "headers" => Map.new(pairs, &{&1["name"], &1["value"]})})

      _without_headers ->
        body
    end
  end
end
