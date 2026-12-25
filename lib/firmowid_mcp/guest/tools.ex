defmodule FirmowidMcp.Guest.Tools do
  @moduledoc "The tools of `FirmowidMcp.Guest`."
  use Ash.Resource, domain: FirmowidMcp.Guest

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.Types.GuestProForma
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation

  # In the format of an agent skill, so the same file can be published as one.
  @skill_path "priv/agent_skills/firmowid-pro-forma/SKILL.md"
  @external_resource @skill_path
  @skill @skill_path
         |> File.read!()
         |> String.split(~r/^---\n/m, parts: 3)
         |> List.last()
         |> String.trim()

  code_interface do
    define :check_foreign_invoice
    define :create_pro_forma, args: [:pro_forma]
    define :open_e_invoice
    define :explain_pro_forma
  end

  actions do
    action :check_foreign_invoice, :map do
      description "What a Polish seller writes on an invoice for a service sold to a company abroad: the VAT rate code, " <>
                    "the annotation and NBP's rate of the right day, with the buyer checked in VIES and the due date of " <>
                    "the EC sales list. For services taxed where the buyer is (art. 28b), such as programming, design or " <>
                    "marketing. Never answer these from memory: the rate and VIES change."

      allow_nil? false

      argument :eu_vat_number, :string,
        description: "The buyer's EU VAT number with its country code. Omit it for a company outside the EU."

      argument :service_done_on, :date, allow_nil?: false
      argument :invoice_issued_on, :date, allow_nil?: false
      argument :net_amount, :decimal, allow_nil?: false
      argument :currency, :string, allow_nil?: false, constraints: [match: ~r/^[A-Z]{3}$/]

      run fn %{arguments: args}, _context ->
        with {:error, reason} <-
               Firmowid.Invoicing.ForeignService.answer(
                 args[:eu_vat_number],
                 args.service_done_on,
                 args.invoice_issued_on,
                 args.net_amount,
                 args.currency
               ) do
          {:error, InvalidArgument.exception(field: reason, message: "could not be checked")}
        end
      end
    end

    action :create_pro_forma, :map do
      description "Make a pro forma, a request for payment from one Polish company to another, and return the link to " <>
                    "its page with the PDF. It is not an invoice and nothing is sent to anyone or saved: the link itself " <>
                    "carries the document. Collect every detail from the user first and never make one up. " <>
                    "Give the user the page link exactly as returned, and the total. A private buyer is not supported."

      allow_nil? false

      argument :pro_forma, GuestProForma, allow_nil?: false

      run fn %{arguments: %{pro_forma: guest}}, _context ->
        document = guest |> GuestProForma.pro_forma() |> Document.from_pro_forma()

        case GuestNavigation.token(guest) do
          {:ok, token} ->
            {:ok,
             %{
               page: FirmowidMcp.endpoint().url() <> GuestNavigation.pro_forma_path(token),
               page_opens_for_days: GuestNavigation.valid_days(),
               number: document.invoice_number,
               net: Money.new(document.currency, document.net_value),
               vat: Money.new(document.currency, document.vat_value),
               total_to_pay: document.amount_due,
               due_date: document.due_date,
               what_next:
                 "Tell the user both: 1. This is a request for payment, not an invoice; once the client pays, the seller " <>
                   "has to issue a VAT invoice in KSeF. 2. The page has the button \"Zapisz w Firmowidzie\": in an account " <>
                   "with the bank connected, Firmowid finds the client's transfer and proposes the invoice, filled in " <>
                   "from this pro forma. The user checks and issues it."
             }}

          {:error, :too_long} ->
            {:error,
             InvalidArgument.exception(
               field: :pro_forma,
               message: "is too long for a link: shorten the item names and the note, or join items"
             )}
        end
      end
    end

    action :open_e_invoice, :map do
      description "Show a Polish e-invoice (a KSeF FA(3) XML file) as a readable document. Returns the page where the " <>
                    "user picks the file, and the command that turns the file into a PDF when you can run commands on " <>
                    "the user's computer. The document is always made from the original file, so never retype the XML. " <>
                    "Also returns what the fields mean, for when you have read the file and explain it."

      allow_nil? false

      run fn _input, _context ->
        page = FirmowidMcp.endpoint().url() <> GuestNavigation.e_invoice_path()

        {:ok,
         %{
           page: page,
           command: "curl -sS --fail-with-body -F plik=@faktura.xml -o faktura.pdf #{page}",
           if_the_command_fails:
             "A non-zero exit means no PDF was made. faktura.pdf then holds the reason as text: tell the user " <>
               "the reason and delete that file.",
           privacy: "The file is turned into a PDF and not saved.",
           fields: %{
             "Podmiot1" => "seller",
             "Podmiot2" => "buyer",
             "RodzajFaktury" =>
               "VAT: invoice, ZAL: advance invoice, ROZ: settlement invoice, UPR: simplified invoice, " <>
                 "KOR, KOR_ZAL, KOR_ROZ: corrections. The amounts of a correction are differences, not new totals",
             "P_1" => "issue date",
             "P_2" => "invoice number",
             "P_6" => "sale date",
             "P_15" => "total gross amount",
             "FaWiersz" =>
               "a line: P_7 name, P_8B quantity, P_9A net unit price, P_11 net value, P_12 VAT rate; " <>
                 "in a correction StanPrzed=1 marks the line before the correction",
             "Platnosc" =>
               "payment: Zaplacono=1 paid, TerminPlatnosci due date, RachunekBankowy/NrRB account. Without it the " <>
                 "file does not say whether the invoice is paid"
           }
         }}
      end
    end

    action :explain_pro_forma, :string do
      description "Why only a pro forma can be made without an account, how it differs from a VAT invoice, and how it " <>
                    "becomes one after the payment. Call it before you answer such a question."

      allow_nil? false
      run fn _input, _context -> {:ok, @skill} end
    end
  end
end
