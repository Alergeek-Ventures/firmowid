defmodule Firmowid.Invoicing.Actions.PrepareTransfers do
  @moduledoc """
  Builds the title of each transfer (`Firmowid.Invoicing.TransferTitle`) and notes only what needs
  checking: a misread number and the VAT status of the seller.

  The duty to give the KSeF number between active VAT payers is art. 108g of the VAT Act:
  https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Core.Nip
  alias Firmowid.Core.Services.RegisterRateLimiter
  alias Firmowid.Core.Services.VatApiClient
  alias Firmowid.Degradation
  alias Firmowid.Invoicing.TransferTitle
  alias Firmowid.Ksef.InvoiceNumber
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @vat_statuses %{
    "C" => :active,
    "Z" => :exempt,
    "N" => :not_registered,
    "B" => :not_registered,
    "I" => :invalid_nip
  }

  @impl true
  def run(%{arguments: arguments}, _opts, context) do
    payer = payer_nip(arguments[:payer_nip], context)
    invoices = Enum.map(arguments.invoices, &read/1)

    statuses =
      [payer | Enum.map(invoices, & &1.seller_nip)]
      |> Enum.filter(&Nip.valid?/1)
      |> ask(&vat_status(&1, context.actor))

    payer_status = status(payer, statuses)

    {:ok,
     %{
       checked_on: LocalDate.today(),
       payer_vat_status: to_string(payer_status),
       payer_note: payer_note(payer_status),
       transfers: Enum.map(invoices, &transfer(&1, payer_status, status(&1.seller_nip, statuses))),
       caution:
         "The bank account was not checked. The VAT status is as of today, and nothing here proves that the invoice is " <>
           "genuine; the user decides and sends the transfer in their bank."
     }}
  end

  defp payer_nip(nip, _context) when is_binary(nip), do: Nip.normalize_digits(nip)
  defp payer_nip(nil, %{tenant: nil}), do: nil

  defp payer_nip(nil, %{actor: actor, tenant: tenant}),
    do: Core.get_organization!(tenant, scope: %Scope{actor: actor, tenant: tenant}).nip

  defp read(invoice) do
    %{
      seller_nip: Nip.normalize_digits(invoice.seller_nip),
      invoice_number: invoice.invoice_number |> String.replace(~r/\s+/u, " ") |> String.trim(),
      ksef_number: compact(invoice[:ksef_number])
    }
  end

  defp compact(nil), do: nil

  defp compact(number) do
    case number |> String.replace(~r/[\s\p{Cf}]/u, "") |> String.upcase() do
      "" -> nil
      number -> number
    end
  end

  # Every question once, a few at a time, since each may wait for the register.
  defp ask(questions, answer) do
    questions
    |> Enum.uniq()
    |> Task.async_stream(&{&1, answer.(&1)}, max_concurrency: 5, timeout: :infinity)
    |> Map.new(fn {:ok, answered} -> answered end)
  end

  defp vat_status(nip, actor) do
    with :ok <- guest_share(actor), {:ok, code} <- VatApiClient.fetch_status(nip) do
      Map.get(@vat_statuses, code, :not_checked)
    else
      {:error, :rate_limited} ->
        :not_checked

      {:error, reason} ->
        Degradation.report(reason, :transfer_check)
        :not_checked
    end
  end

  # People without an account share a small part of the limit, so they cannot use up the customers'.
  defp guest_share(nil), do: RegisterRateLimiter.acquire(:mf_guest)
  defp guest_share(_actor), do: :ok

  defp status(nil, _statuses), do: :not_given
  defp status(nip, statuses), do: Map.get(statuses, nip, :invalid_nip)

  defp transfer(invoice, payer_status, seller_status) do
    ksef = ksef_number(invoice)

    %{
      seller_nip: invoice.seller_nip,
      invoice_number: invoice.invoice_number,
      transfer_title:
        TransferTitle.build(
          if(ksef in [:ok, :unverified], do: invoice.ksef_number),
          invoice.invoice_number
        ),
      seller_vat_status: seller_status,
      notes:
        Enum.reject(
          [ksef_note(ksef, payer_status, seller_status), seller_note(seller_status)],
          &is_nil/1
        )
    }
  end

  defp ksef_number(%{ksef_number: nil}), do: :missing

  defp ksef_number(%{ksef_number: number, seller_nip: seller_nip}) do
    case InvoiceNumber.seller_nip(number) do
      :error ->
        :misread

      {checked, nip} ->
        if(other_seller?(nip, seller_nip), do: {:other_seller, nip}, else: checked)
    end
  end

  # A misread NIP says nothing against the number.
  defp other_seller?(nip, seller_nip), do: nip != seller_nip and Nip.valid?(seller_nip)

  defp ksef_note(:ok, _payer_status, _seller_status), do: nil

  defp ksef_note(:misread, _payer_status, _seller_status),
    do:
      "The KSeF number is misread: its checksum does not match. Read it again from the invoice. The title is without it."

  # The duty covers the invoices of KSeF 1.0 as well, so the number stays in the title.
  defp ksef_note(:unverified, _payer_status, _seller_status),
    do:
      "The KSeF number has the format used until January 2026. It stays in the title, but its checksum cannot be " <>
        "checked, so compare it with the invoice character by character."

  defp ksef_note({:other_seller, nip}, _payer_status, _seller_status),
    do:
      "The KSeF number belongs to an invoice of the seller with NIP #{nip}, not of this one. Check both on the invoice. " <>
        "The title is without the number."

  defp ksef_note(:missing, payer_status, seller_status)
       when payer_status in [:active, :not_given, :not_checked, :invalid_nip] and seller_status in [:active, :not_checked],
       do:
         "There is no KSeF number. From 1 January 2027 an active VAT payer who pays another one must give it in the " <>
           "title (art. 108g of the VAT Act). Find it on the invoice or in KSeF; only an invoice that is not in KSeF goes without it."

  defp ksef_note(:missing, _payer_status, _seller_status), do: nil

  defp payer_note(:invalid_nip),
    do: "The payer's NIP is misread: its check digit does not match. Read it again from the invoice."

  defp payer_note(_status), do: nil

  defp seller_note(:active), do: nil

  defp seller_note(:invalid_nip),
    do: "The seller's NIP is misread: its check digit does not match. Read it again from the invoice."

  defp seller_note(:not_checked), do: "The seller's VAT status could not be checked now. Try again later."

  defp seller_note(_exempt_or_not_registered),
    do: "The seller is not an active VAT payer today. If the invoice charges VAT, ask the seller about it before paying."
end
