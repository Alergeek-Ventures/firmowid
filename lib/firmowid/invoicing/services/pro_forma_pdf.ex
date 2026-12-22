defmodule Firmowid.Invoicing.Services.ProFormaPdf do
  @moduledoc "Renders the PDF of a pro forma, the same for a download and for the e-mail."

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.Services.SalesInvoiceBasePdf
  alias Firmowid.Scope

  @doc "Renders the pro forma of the organization, with its logo."
  @spec generate(ProFormaInvoice.t(), Firmowid.Core.Organization.t(), Scope.t()) ::
          {:ok, binary()} | {:error, term()}
  def generate(%ProFormaInvoice{} = pro_forma, organization, %Scope{} = scope) do
    pro_forma
    |> Document.from_pro_forma()
    |> SalesInvoiceBasePdf.render(
      show_vat: organization.is_vat_payer,
      logo_url: Invoicing.get_logo_url(organization.id, scope: scope),
      firmowid_branding: Invoicing.firmowid_branding?(organization)
    )
  end
end
