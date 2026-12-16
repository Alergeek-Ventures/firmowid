defmodule FirmowidWeb.Onboarding.Controllers.BankController do
  @moduledoc """
  Where the bank sends the visitor back (GoCardless appends `ref`, the requisition, or an `error`).
  The requisition names the draft, so the return works in a browser that has no cookie of the flow,
  as when a bank's app opens the link: that browser is told the bank is saved and sent back to the
  one the flow runs in. In the visitor's own browser the flow goes on at the bank step, which shows
  what the bank answered.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Core
  alias FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
  alias FirmowidWeb.Onboarding.Navigation

  @doc "Takes the return from the bank."
  def return(conn, %{"institution" => institution} = params) do
    case handle(params) do
      %{draft_id: draft_id, bank_state: state} ->
        if own_draft?(conn, draft_id),
          do: redirect(conn, to: bank_path(state, institution)),
          else:
            redirect(conn,
              to: Navigation.bank_elsewhere_path(if(state == :failed, do: "blad", else: "ok"))
            )

      # A repeated or late return: nothing waits for it.
      nil ->
        redirect(conn, to: Navigation.path(:bank))
    end
  end

  defp handle(%{"ref" => ref} = params) do
    with {:ok, requisition_id} <- Ecto.UUID.cast(ref),
         {:ok, result} <-
           Core.handle_onboarding_bank_return(requisition_id, params["error"], params["details"]) do
      result
    else
      _unknown -> nil
    end
  end

  defp handle(_params), do: nil

  defp own_draft?(conn, draft_id) do
    token = get_session(conn, OnboardingDraftSession.session_key())

    case token && Core.get_onboarding_draft!(token) do
      %{id: ^draft_id} -> true
      _other -> false
    end
  end

  # The bank that failed is named in the path the bank returned to.
  defp bank_path(:failed, institution), do: Navigation.path(:bank) <> "?" <> URI.encode_query(blad: institution)

  defp bank_path(_state, _institution), do: Navigation.path(:bank)
end
