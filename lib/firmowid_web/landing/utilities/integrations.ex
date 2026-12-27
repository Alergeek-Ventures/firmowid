defmodule FirmowidWeb.Landing.Utilities.Integrations do
  @moduledoc """
  The public integrations page: every external service Firmowid uses, what data
  reaches it and who enables it.

  The entries live only here, so a change to an integration is one edit. The
  legal texts link to this page, so every sentence states what the code does:
  when a call to a provider changes (a field sent, a trigger, a new provider),
  change its entry in the same pull request.

  The page stays unpublished until the new legal texts go live (FIR-443).
  `published?/0` reads the `:integrations_page_published` flag: true outside
  production, false there until the flag is flipped in `config/config.exs`.
  """

  use Gettext, backend: Firmowid.Gettext

  @type entry :: %{
          name: String.t(),
          purpose: String.t(),
          data: String.t(),
          activation: String.t()
        }

  @type group :: %{
          title: String.t(),
          intro: String.t(),
          note: String.t() | nil,
          entries: [entry()]
        }

  @doc "Whether the page is published, shown in the sitemap and linked in the footer."
  @spec published?() :: boolean()
  def published?, do: Application.get_env(:firmowid, :integrations_page_published, false)

  @doc "The page title, also used as its heading."
  @spec title() :: String.t()
  def title, do: gettext("Integrations and providers")

  @doc "The page meta description."
  @spec description() :: String.t()
  def description, do: gettext("Which external services Firmowid uses, what data reaches them and who enables them.")

  @doc "The paragraph under the heading."
  @spec intro() :: String.t()
  def intro,
    do:
      gettext(
        "Firmowid uses external services to issue invoices, fetch invoices and transfers, read documents and run the application. Below we describe each of them: what it is for, what data it receives or gives us, and when."
      )

  @doc "The page sections, in display order."
  @spec groups() :: [group()]
  def groups do
    [
      %{
        title: gettext("Integrations you connect"),
        intro:
          gettext(
            "You connect these yourself; none of them works until you do. KSeF, the bank account and Stripe are connected by an administrator of the company; an AI app is connected by the person who uses it; any member can create a personal API key, and an administrator a company key."
          ),
        note: nil,
        entries: connect_entries()
      },
      %{
        title: gettext("AI features"),
        intro:
          gettext(
            "These features send data to OpenAI or Anthropic, directly or through OpenRouter. OpenAI Ireland Ltd and Anthropic Ireland, Limited process the data under data processing agreements with standard contractual clauses; OpenRouter, Inc. passes it on without storing its content. The data is not used to train models. OpenAI and Anthropic keep the data we send and the responses in their abuse logs for up to 30 days. When the model searches the web, the query goes to the services the model's provider uses, on their terms."
          ),
        note:
          gettext(
            "Matching transfers to invoices is done by Firmowid's own program on our server, not by an AI provider."
          ),
        entries: ai_entries()
      },
      %{
        title: gettext("Infrastructure and shared tools"),
        intro: gettext("These services work in the background; you do not connect them."),
        note: nil,
        entries: shared_entries()
      }
    ]
  end

  @doc "Every entry of the page, in display order."
  @spec entries() :: [entry()]
  def entries, do: Enum.flat_map(groups(), & &1.entries)

  @doc "The sentence pointing to the Privacy Policy."
  @spec privacy_note() :: String.t()
  def privacy_note, do: gettext("The rules for processing personal data are in the Privacy Policy.")

  defp connect_entries do
    [
      %{
        name: gettext("KSeF (Ministry of Finance)"),
        purpose:
          gettext("Sending sales invoices and fetching invoices in which your company is the seller or the buyer."),
        data:
          gettext(
            "We send each invoice as an FA(3) file: the names, tax identifiers and addresses of the seller and the buyer, the line items and amounts, the payment terms, your bank account number and the invoice note. For a private person from Poland we send no identification number, not even a PESEL you entered; for a buyer from abroad we send the number you entered. From KSeF we fetch invoices in which your company is the seller or the buyer."
          ),
        activation:
          gettext(
            "An administrator connects KSeF in the company settings with a Trusted Profile, a KSeF certificate or a token. From then on every invoice you issue is sent automatically, and invoices are fetched every two hours."
          )
      },
      %{
        name: gettext("Bank account (GoCardless)"),
        purpose:
          gettext("Open Banking: reading account numbers, balances and transfers so they can be matched to invoices."),
        data:
          gettext(
            "We send GoCardless the bank you chose and the web address to return to. You sign in at your bank, and GoCardless passes us the account number and its holder, the balances, and the transfers from up to the last 90 days, then new ones every two days while the consent is valid and the account is within the number of bank accounts your plan allows: each with its date, amount, title and the other party's name and account number. According to GoCardless's terms, the service for users in the European Economic Area is provided by GoCardless SAS (Paris), and GoCardless and Firmowid are separate controllers of this data: GoCardless does not process it on our behalf."
          ),
        activation:
          gettext("An administrator connects the account. The consent is valid for 90 days and then has to be renewed.")
      },
      %{
        name: gettext("Your Stripe account"),
        purpose:
          gettext(
            "Turning payments and refunds in your Stripe account into invoices and corrections in Firmowid, sent to KSeF."
          ),
        data:
          gettext(
            "From your Stripe account we read payments, refunds, their line items and the buyer's data: name or company name, e-mail address, address and tax identifiers. Stripe's answer also contains the card's brand, last four digits and expiry date; we do not save them and keep only the kind of payment method, such as card or BLIK. We change nothing in your payments, customers or products in Stripe. A Polish company receives its invoice through KSeF; a private person or a buyer from abroad gets it by e-mail at the address Stripe has."
          ),
        activation:
          gettext(
            "Once KSeF is connected, an administrator connects Stripe in the integrations settings, with a read-only key or by installing the Firmowid app in Stripe. Disconnecting uninstalls the app."
          )
      },
      %{
        name: gettext("AI apps you connect (ChatGPT, Claude, Cursor)"),
        purpose: gettext("Working on your company's data in an AI app you choose."),
        data:
          gettext(
            "The app receives the results of the Firmowid tools it calls: data of the company you pick on the consent screen, and your own profile if the app changes it. The company's data can include people's data, such as counterparties and, when an administrator connects the app, employees' pay. What the app does with the data is governed by the terms you accepted with the app's provider. That provider does not process the data on our behalf."
          ),
        activation:
          gettext(
            "When you add the Firmowid MCP server in the app and sign in with your Firmowid account. The consent screen lists what the app may do. You can disconnect the app in the settings."
          )
      },
      %{
        name: gettext("API keys"),
        purpose: gettext("Connecting your own programs and other systems to Firmowid."),
        data:
          gettext(
            "Whoever holds a key receives the results of the requests made with it: the company's data within the role of the key, which can include people's data. A personal key acts as the person who created it; a company key acts with the role an administrator chose. What the system holding the key does with the data is decided by whoever gave it the key. The provider of that system does not process the data on our behalf."
          ),
        activation:
          gettext(
            "When someone creates a key in the settings and gives it to a program. Every member can create personal keys; an administrator can create company keys. A key works until it is deleted or its last day passes. A personal key also stops working when its owner leaves the company, changes their password or deletes their account."
          )
      }
    ]
  end

  defp ai_entries do
    [
      %{
        name: gettext("Reading uploaded documents"),
        purpose:
          gettext(
            "Reading a cost invoice, an employment contract, an employee declaration or a payroll document from a PDF, a Word file or a photo, and saving its data."
          ),
        data:
          gettext(
            "The whole uploaded file, with all the personal data in it, and the instruction to read the data go to OpenAI."
          ),
        activation:
          gettext(
            "When you upload a document. A cost invoice or an employee document is saved in the application at once; a file that cannot be read is marked as failed."
          )
      },
      %{
        name: gettext("Reading delegation expense documents"),
        purpose: gettext("Reading a ticket, an invoice or a receipt added to a delegation."),
        data:
          gettext(
            "The uploaded file goes to OpenAI with the instruction to read the document number and gross amount, the route and times for a ticket, the place and dates for accommodation, and with the delegation's dates as context."
          ),
        activation:
          gettext(
            "When you add a document to a delegation expense. The expense is saved at once with what was read; you can correct it."
          )
      },
      %{
        name: gettext("Categories in Analysis"),
        purpose: gettext("Choosing the cost or revenue category of an entry in Analysis."),
        data:
          gettext(
            "For each entry OpenAI receives whether it is a cost or a revenue, the counterparty's name and its registered main activity from public registers, the invoice lines or the transfer title, the amount, and your industry's categories with the examples you confirmed. A transfer title can contain personal data."
          ),
        activation:
          gettext(
            "When an administrator or a member with the accounting role opens Analysis, then every hour for new entries without a category, and again after a category is corrected. An administrator or a member with the accounting role can change a category."
          )
      },
      %{
        name: gettext("Invoice item suggestions"),
        purpose: gettext("Suggesting item names, quantities, prices and VAT rates from your previous invoices."),
        data:
          gettext(
            "Your registered activity (PKD) and the items from your sales invoices of the last year, with their quantity, unit, net price, currency and VAT rate, go to OpenAI."
          ),
        activation: gettext("Firmowid refreshes them at most once a month; you see them while you create an invoice.")
      },
      %{
        name: gettext("Cleaning up counterparty data"),
        purpose: gettext("Tidying the name and address of a counterparty that Firmowid proposes from your invoices."),
        data:
          gettext(
            "OpenAI receives whether the counterparty is a company or a private person, the name from the invoice, the first name and surname, the tax identifier, the country, the address from the invoice, and the name and address from the VAT white list or GUS. The model may search the web for a company, never for a private person."
          ),
        activation: gettext("When an administrator opens the page with counterparty suggestions.")
      },
      %{
        name: gettext("Finding a counterparty's website"),
        purpose: gettext("Finding the website whose icon stands for a company on the counterparty list."),
        data:
          gettext(
            "If the company's e-mail address is on its own domain, we take that domain and send nothing. Otherwise the company's name, short name, country and tax identifier go to OpenAI, and the model searches the web. A sole trader saved as a company is searched for by its name, which can be a person's name. Counterparties saved as private persons are never looked up."
          ),
        activation:
          gettext(
            "Right after a company counterparty is saved or its details change, and daily for those not yet looked up."
          )
      },
      %{
        name: gettext("Describing cost invoices"),
        purpose: gettext("A short description of what a cost invoice is for, and the display name of its seller."),
        data:
          gettext(
            "To choose the seller's display name, OpenAI receives the seller's name, tax identifier and address and up to five invoice items, with up to 20 display names your company already uses for sellers with the same tax identifier or name; for a seller that has no display name yet, the model also searches the web. To write the description, OpenAI receives the seller's name, display name and activity, and all the invoice items."
          ),
        activation: gettext("Automatically when a cost invoice comes from KSeF or from an uploaded document.")
      },
      %{
        name: gettext("Assistant in the app"),
        purpose:
          gettext(
            "A conversation in which the assistant prepares an invoice, finds transfers and answers questions about the company's data."
          ),
        data:
          gettext(
            "Through OpenRouter, the model's provider, Anthropic or OpenAI, receives your messages and the conversation history, your name (or your e-mail address if you gave no name) and role, what you opened the assistant from (an invoice, a transfer, an employee, a project or an Analysis view), and the results of the tools the assistant uses, such as invoices, transfers, counterparties, working time and Analysis data."
          ),
        activation: gettext("When you write to the assistant, in the plans that include it.")
      }
    ]
  end

  defp shared_entries do
    [
      %{
        name: "OVH Sp. z o.o.",
        purpose: gettext("The servers on which Firmowid runs, with the database and your files."),
        data:
          gettext(
            "All the data in the application. The servers, the database and the files are in OVH's data centre in Warsaw, and OVH keeps them only in Poland. OVH Sp. z o.o. has its registered office at ul. Powstańców Śląskich 9, 53-332 Wrocław."
          ),
        activation: gettext("Always; this cannot be turned off.")
      },
      %{
        name: "Stripe Payments Europe, Limited",
        purpose: gettext("Collecting payments for a paid plan."),
        data:
          gettext(
            "Stripe receives the company's name, address and NIP, the e-mail address of the company's owner and the company's identifier in Firmowid. You enter the card and billing details at Stripe."
          ),
        activation:
          gettext(
            "When you open Stripe's payment page for a paid plan, even if you do not finish the payment, or when our team opens your company's page in the Stripe dashboard."
          )
      },
      %{
        name: "Resend",
        purpose:
          gettext(
            "Sending e-mails: account confirmation, e-mail change and password reset; the welcome message; invoices, corrections and payment reminders to your buyers; KSeF digests; notices about leave, delegations, working time, contracts, Stripe payments and plan limits."
          ),
        data:
          gettext(
            "The recipient's address, the message and its attachments, such as an invoice PDF or a file attached to a leave request. The recipients include your buyers. Resend only sends e-mail and receives none for us. The data is in the USA under the standard contractual clauses."
          ),
        activation: gettext("Whenever Firmowid sends an e-mail, also when you send an invoice to a buyer.")
      },
      %{
        name: "Sentry",
        purpose: gettext("Detecting errors and failures and collecting technical logs."),
        data:
          gettext(
            "Technical data about the error, the page and the action, the browser, the identifiers of the user and the company, and log entries. Errors carry an IP address from our own infrastructure or from Cloudflare rather than yours; Sentry determines the country and city from that address and keeps them, not the address itself. After you accept analytics, also a recording of the moments around an error, with text, form fields and media masked. The data is in the EU; errors and recordings are kept for 90 days, logs for 30 days."
          ),
        activation:
          gettext(
            "Whenever an error happens on our server or in your browser and whenever the application writes a log entry, whatever you choose in the cookie banner. A recording is made only after you accept analytics."
          )
      },
      %{
        name: "PostHog",
        purpose:
          gettext(
            "Analytics of how the application is used and, after you accept analytics or when you ask the support form to record a problem, recordings of your sessions in the application."
          ),
        data:
          gettext(
            "Events about how the application is used, without invoice contents or counterparty data. For a signed-in account the events are linked to the account and the company, and our server sets the account's e-mail address on its PostHog profile. Our server also asks PostHog which features to turn on for your account, sending the account's identifier and e-mail address, the company and your role. Events from your browser carry your IP address, and so do the events our server sends when you submit the registration form, start or finish signing in with Google, Facebook or Apple, create your account or sign in. PostHog uses the address to determine an approximate location (country, region, city, time zone and the coordinates of the city's centre) and does not store the address. After you accept analytics, also a recording of your session in the application: all text and form fields are masked; images, icons, document previews and embedded pages are not recorded; page addresses are recorded without record identifiers, search text and tokens. The recording is linked to your account and shows the layout and styling of the page, the size of your window, your clicks, scrolling and mouse movement, your typing, shown as an asterisk for every character, and whether checkboxes are ticked. A message from the support form becomes a ticket in PostHog with its text and your account's e-mail address; a note only our team sees adds your role, the company, the page you sent it from, your browser and a link to your session recording. Screenshots and files you add to the message stay in Firmowid's storage, and the note links them for our team. The data is in the EU; events are kept for 7 years and recordings for 30 days."
          ),
        activation:
          gettext(
            "Our server sends events about a signed-in account and asks which features to turn on whatever you choose in the cookie banner, and, unless you rejected analytics, anonymous events from the registration and sign-in pages; these events record that choice. Your browser sends events before you choose, without cookies and with a random identifier that is not stored; after you accept, with cookies and linked to your account. After you reject, your browser sends nothing to PostHog, but the events our server sends when you register or sign in still carry your IP address and give your profile a location. A recording is made only for a signed-in member of a company inside the application who accepted analytics, never on public pages or on the registration and sign-in pages. When you click “Record the problem” in the support form, we record your tab even before you choose in the cookie banner, until you click “Done”; after you reject analytics the form does not offer it. A recording stops when you withdraw your consent, sign out or leave the application, and in other open tabs when they are reloaded."
          )
      },
      %{
        name: "Cloudflare",
        purpose: gettext("A proxy in front of the application."),
        data:
          gettext("All traffic to the application, with what you enter and your IP address, passes through Cloudflare."),
        activation: gettext("Always.")
      },
      %{
        name: "Google",
        purpose: gettext("Signing in with Google, the profile picture and icons of counterparties' websites."),
        data:
          gettext(
            "When you sign in, Google passes us your e-mail address and whether it is confirmed, your name, your account identifier and the address of your profile picture; we keep the e-mail address, the identifier and Google's sign-in tokens. At sign-in we download the picture for each of your own profiles in a company that has no picture. For a counterparty's icon our server asks Google and gives it only the website's domain."
          ),
        activation:
          gettext("When you sign in with Google and when the counterparty list shows a company whose website we found.")
      },
      %{
        name: "Facebook",
        purpose: gettext("Signing in with Facebook."),
        data:
          gettext(
            "Facebook passes us your e-mail address and account identifier, and learns that you use Firmowid. We keep the identifier until you disconnect the account in the settings, and the e-mail address if you create your Firmowid account with it; we do not keep Facebook's sign-in tokens."
          ),
        activation:
          gettext("Once we turn it on: when you sign in with Facebook or connect a Facebook account in the settings.")
      },
      %{
        name: "Apple",
        purpose: gettext("Signing in with Apple and forwarding the messages we send to a relay address."),
        data:
          gettext(
            "Apple passes us your e-mail address, or a relay address that hides it (“Hide My Email”), and your account identifier, and learns that you use Firmowid. We keep the identifier until you disconnect the account in the settings, and the address if you create your Firmowid account with it; we do not keep Apple's sign-in tokens. Apple forwards the messages we send to a relay address, including their content."
          ),
        activation:
          gettext(
            "Once we turn it on: when you sign in with Apple or connect an Apple account in the settings, and when we write to a relay address."
          )
      },
      %{
        name: gettext("Public registers"),
        purpose: gettext("Checking company data in the VAT white list, KRS, CEIDG, GUS (REGON) and VIES."),
        data:
          gettext(
            "Each register receives the number needed for the lookup: the NIP goes to the VAT white list, CEIDG and GUS, the KRS number saved for the counterparty or found in the VAT white list or GUS goes to KRS, and the country and EU VAT number go to VIES. These are the numbers of your company and of your counterparties. When a user checks an account before paying, the VAT white list also receives that account's number."
          ),
        activation:
          gettext(
            "When you type a NIP to fill in a counterparty or to create a company; when a counterparty's tax identifier or your company's NIP is saved, and again every week; when an invoice is checked before it is issued: a Polish buyer's NIP in the registers, an EU buyer's VAT number in VIES; when Firmowid proposes counterparties from invoices; when Analysis chooses categories and when item suggestions are prepared."
          )
      },
      %{
        name: gettext("NBP (National Bank of Poland)"),
        purpose: gettext("Exchange rates for invoices and delegation settlements in other currencies."),
        data:
          gettext("We send the currency and the date for which we need the rate. No data about your company goes there."),
        activation: gettext("When an invoice or a delegation needs an amount converted from another currency.")
      },
      %{
        name: "Open Exchange Rates",
        purpose:
          gettext(
            "Exchange rates for showing three things in złoty: the “Total paid” column on the counterparty list, the paid totals on a counterparty's page and the tax forecast."
          ),
        data: gettext("We send the date and our application identifier. No data about your company goes there."),
        activation:
          gettext(
            "When the counterparty list, a counterparty's page or the tax forecast needs the rates for a day we have not stored yet."
          )
      }
    ]
  end
end
