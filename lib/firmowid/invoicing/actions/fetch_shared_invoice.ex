defmodule Firmowid.Invoicing.Actions.FetchSharedInvoice do
  @moduledoc """
  Fetches the invoice chain a public share token authorizes, with the
  organization's VAT display setting, a short-lived logo URL and whether the
  invoices carry Firmowid's branding (`Firmowid.Invoicing.firmowid_branding?/1`).

  The root invoice is found with an Ecto query: Ash multitenancy needs the
  tenant before querying, and the tenant is known only once the invoice is
  found. Only the VAT display setting, the branding choice with the plan it
  depends on and that organization's own logo path join the lookup; no general
  organization or blob read is granted. The chain is then read through Ash with
  the discovered tenant and the root token.
  """

  use Ash.Resource.Actions.Implementation

  import Ecto.Query

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.S3Client

  @impl true
  def run(input, _opts, context) do
    share_token = input.arguments.token
    opts = Ash.Context.to_opts(context)

    case root_invoice_row(share_token) do
      nil ->
        {:ok, nil}

      {root_invoice_id, org_id, show_vat, logo_path, branding} ->
        read_opts =
          opts
          |> Keyword.delete(:tenant)
          |> Keyword.put(:tenant, org_id)

        case SalesInvoiceChain.fetch_public_shared_chain!(root_invoice_id, share_token, read_opts) do
          # The link was revoked between the lookup above and this read.
          [] ->
            {:ok, nil}

          [invoice | _corrections] ->
            logo_url =
              if logo_path do
                {:ok, url} = S3Client.presigned_get_url(logo_path, expires_in: 200)
                url
              end

            {:ok,
             %{
               invoice: invoice,
               show_vat: show_vat,
               logo_url: logo_url,
               firmowid_branding: Invoicing.firmowid_branding?(branding)
             }}
        end
    end
  end

  # A token may name any invoice but a correction: a linked or collective correction has no
  # document of its own. One that corrected a document issued outside KSeF does.
  defp root_invoice_row(share_token) do
    SalesInvoice
    |> join(:inner, [i], o in Organization, on: o.id == i.organization_id)
    |> join(:left, [i, o], b in Blob, on: b.id == o.avatar_blob_id and b.organization_id == i.organization_id)
    |> where([i], i.share_token == ^share_token)
    |> where(
      [i],
      fragment(
        "? IS NOT NULL AND (? NOT IN ('kor', 'kor_advance', 'kor_settlement') OR (? IS NULL AND NOT EXISTS (SELECT 1 FROM sales_invoice_correction_shares s WHERE s.correction_id = ?)))",
        i.ksef_invoice_kind,
        i.ksef_invoice_kind,
        i.corrected_invoice_id,
        i.id
      )
    )
    |> select([i, o, b], {
      i.id,
      i.organization_id,
      o.is_vat_payer,
      b.blob_path,
      %{billing_plan: o.billing_plan, hide_firmowid_branding: o.hide_firmowid_branding}
    })
    |> Firmowid.Repo.one(skip_organization_id: true)
  end
end
