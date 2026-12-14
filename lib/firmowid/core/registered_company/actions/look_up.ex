defmodule Firmowid.Core.RegisteredCompany.Actions.LookUp do
  @moduledoc """
  Looks up the company a signed-in user is creating an organization for.

  The VAT white list gives the name, the working address and the VAT status, GUS
  the name and address of a business outside VAT; the cached public registers
  give the predominant activity (PKD), from which the
  industry is suggested. The activity is only a suggestion, so a register failure
  leaves it out instead of failing the lookup, and is reported (`Degradation`).
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Core.Nip
  alias Firmowid.Core.Services.CompanyRegister
  alias Firmowid.Core.Services.GusApiClient
  alias Firmowid.Core.Services.VatApiClient
  alias Firmowid.Degradation
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Gusex.Types.Podmiot

  @impl true
  def run(input, _opts, _context) do
    nip = Nip.normalize_digits(input.arguments.nip)

    case VatApiClient.fetch_by_nip(nip) do
      {:ok, %{"result" => %{"subject" => nil}}} -> from_gus(nip)
      {:ok, %{"result" => %{"subject" => subject}}} -> {:ok, company(nip, subject)}
      {:error, _reason} = error -> error
    end
  end

  defp from_gus(nip) do
    case GusApiClient.find_by_nip(nip) do
      {:ok, nil} ->
        {:ok, nil}

      {:ok, entity} ->
        {:ok, company(nip, entity)}

      # Without the GUS key the owner would be told the company is not in the registers.
      {:error, :not_configured} ->
        Degradation.report(:not_configured, :company_lookup)
        {:ok, nil}

      {:error, _reason} = error ->
        error
    end
  end

  defp company(nip, %Podmiot{} = entity) do
    company(nip, entity."Nazwa", GusApiClient.address(entity), false)
  end

  defp company(nip, subject) do
    company(
      nip,
      subject["name"],
      subject["workingAddress"] || subject["residenceAddress"],
      subject["statusVat"] == "Czynny"
    )
  end

  defp company(nip, name, address, vat_payer?) do
    activity = activity(nip)

    %{
      nip: nip,
      name: name,
      address: address,
      vat_payer?: vat_payer?,
      pkd: activity[:pkd],
      pkd_name: activity[:pkd_name],
      industry: IndustryTemplate.industry_for_pkd(activity[:pkd])
    }
  end

  defp activity(nip) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :company_lookup}, tenant: nil}

    case CompanyRegister.fetch([nip], scope) do
      {:ok, %{^nip => company}} ->
        %{pkd: company.pkd, pkd_name: company.pkd_name}

      {:ok, _companies} ->
        %{}

      {:error, reason} ->
        Degradation.report(reason, :company_activity_lookup)
        %{}
    end
  end
end
