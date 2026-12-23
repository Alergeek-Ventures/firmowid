defmodule Firmowid.Invoicing.Changes.IssueOutsideKsef do
  @moduledoc """
  Issues the invoice outside KSeF: checks that the law allows it (`Firmowid.Ksef.Obligation`),
  stores the exemption, locks the document and e-mails it to the buyer at once.

  It runs in the issuing transaction on the written invoice, so what decides is the data the
  document really has, and a refusal issues nothing. It replaces the KSeF submission, so an action
  runs either this change or `SubmitIssuedInvoice`.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Ksef.Obligation
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc "Checks the obligation, then locks and e-mails the invoice after it is written."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    Ash.Changeset.after_action(changeset, fn changeset, invoice ->
      with {:ok, %{third_parties: parties}} <- Ash.load(invoice, [:third_parties], scope: scope),
           :ok <- check_obligation(%{invoice | third_parties: parties}, changeset.context),
           {:ok, locked} <-
             SalesInvoice.lock_outside_ksef(invoice, %{ksef_exemption: :consumer}, scope: scope),
           {:ok, _result} <-
             Communication.dispatch(locked, :issued_outside_ksef, email_scope(scope)) do
        {:ok, %{invoice | ksef_exemption: locked.ksef_exemption, locked_at: locked.locked_at}}
      end
    end)
  end

  defp check_obligation(invoice, context) do
    obligation =
      case context do
        # Set by PrepareCorrection.
        %{corrected_invoice: original} -> Obligation.of_correction(original, invoice)
        _new_invoice -> Obligation.of_invoice(invoice)
      end

    if Obligation.outside_ksef_allowed?(obligation) do
      :ok
    else
      {:error, InvalidAttribute.exception(field: :outside_ksef, message: Obligation.refusal(obligation))}
    end
  end

  defp email_scope(%Scope{tenant: tenant}) do
    %Scope{actor: %SystemActor{org_id: tenant, role: :sales_invoice_processor}, tenant: tenant}
  end
end
