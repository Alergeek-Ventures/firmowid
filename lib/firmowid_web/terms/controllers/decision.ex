defmodule FirmowidWeb.Terms.Controllers.Decision do
  @moduledoc """
  Records the owner's decision on the current version of the legal texts for the
  organization they work in (`Firmowid.Core.TermsDecision`), with the browser's
  address and `User-Agent`, and leads back to the inbox.

  A plain form post rather than a LiveView event: the LiveView socket does not
  carry the visitor's address behind the proxy, the request does.
  """
  use FirmowidWeb, :controller

  alias Ash.Error.Forbidden
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias FirmowidWeb.Inbox.Utilities.Navigation, as: InboxNavigation
  alias FirmowidWeb.Infrastructure.Utilities.ClientIp
  alias FirmowidWeb.Terms.Utilities.Amendment
  alias FirmowidWeb.Terms.Utilities.Navigation

  @doc """
  Records the posted `decyzja` (see `Navigation.parse_decision/1`) when `wersja`, the version
  whose changes the owner saw, is the current one. The record is the proof of what they accepted.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"decyzja" => value, "wersja" => version}) do
    with true <- version == Terms.version(),
         {:ok, decision} <- Navigation.parse_decision(value) do
      decide(conn, decision)
    else
      _outdated_or_unknown -> invalid(conn)
    end
  end

  def create(conn, _params), do: invalid(conn)

  # A value nobody offered (or none at all), or a page that showed another version, records
  # nothing; the amendment's page shows the current changes.
  defp invalid(conn) do
    conn
    |> LiveToast.put_toast(:error, gettext("Choose whether you accept the new terms."))
    |> redirect(to: Navigation.amendment_path())
  end

  defp decide(conn, decision) do
    organization = conn.assigns.current_org

    # The address falls back from Cloudflare's header to the proxy's and the peer's, so a
    # decision made outside Cloudflare (development) still records one.
    case Core.decide_terms(decision, ClientIp.forwarded(conn), user_agent(conn), scope: conn.assigns.ash_scope) do
      {:ok, _decision} ->
        conn
        |> LiveToast.put_toast(:success, decided_message(decision, organization.display_name))
        |> redirect(to: InboxNavigation.inbox_path(:company))

      {:error, %Forbidden{}} ->
        conn
        |> LiveToast.put_toast(
          :error,
          gettext("Only the owner of the company decides on the new terms.")
        )
        |> redirect(to: Navigation.amendment_path())
    end
  end

  defp user_agent(conn), do: conn |> get_req_header("user-agent") |> List.first()

  defp decided_message(:accepted, organization),
    do: gettext("You accepted the new terms on behalf of %{organization}. Thank you.", organization: organization)

  defp decided_message(:rejected, _organization),
    do:
      gettext(
        "You did not accept the new terms. From %{date}, working in Firmowid will require accepting them; you can change your decision until then.",
        date: Amendment.effective_date()
      )
end
