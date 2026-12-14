defmodule Firmowid.Invoicing.Services.SalesInvoiceSharing do
  @moduledoc """
  Builds and revokes absolute public share URLs for sales invoices.

  Correction invoices share the root VAT invoice token, so every invoice in a
  correction chain resolves to the same public URL.
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Scope
  alias FirmowidWeb.Core.Endpoint

  @doc """
  Generates or reuses the absolute public share URL for a sales invoice.
  """
  @spec get_share_url_for_sales_invoice(SalesInvoice.t(), Scope.t()) ::
          {:ok, String.t()}
  def get_share_url_for_sales_invoice(%SalesInvoice{ksef_invoice_kind: kind} = sales_invoice, %Scope{} = scope)
      when is_correction_kind(kind) do
    root_invoice = SalesInvoiceChain.root_invoice(sales_invoice, scope: scope)

    case root_invoice.share_token do
      nil ->
        {:ok, root_invoice} = SalesInvoice.generate_share_token(root_invoice, scope: scope)

        {:ok, Endpoint.url() <> "/faktura/" <> root_invoice.share_token}

      root_token ->
        {:ok, Endpoint.url() <> "/faktura/" <> root_token}
    end
  end

  def get_share_url_for_sales_invoice(%SalesInvoice{share_token: nil} = sales_invoice, %Scope{} = scope) do
    {:ok, sales_invoice} = SalesInvoice.generate_share_token(sales_invoice, scope: scope)

    {:ok, Endpoint.url() <> "/faktura/" <> sales_invoice.share_token}
  end

  def get_share_url_for_sales_invoice(%SalesInvoice{share_token: token}, %Scope{}) do
    {:ok, Endpoint.url() <> "/faktura/" <> token}
  end

  @doc """
  Revokes the public share URL of the invoice's correction chain by removing the
  root invoice's token, so the URL stops working for the invoice and all its
  corrections. Sharing again generates a new token.
  """
  @spec revoke_share_url_for_sales_invoice(SalesInvoice.t(), Scope.t()) ::
          {:ok, SalesInvoice.t()} | {:error, Ash.Error.t()}
  def revoke_share_url_for_sales_invoice(%SalesInvoice{} = sales_invoice, %Scope{} = scope) do
    sales_invoice
    |> SalesInvoiceChain.root_invoice(scope: scope)
    |> SalesInvoice.revoke_share_token(scope: scope)
  end
end
