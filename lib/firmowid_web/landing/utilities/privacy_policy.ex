defmodule FirmowidWeb.Landing.Utilities.PrivacyPolicy do
  @moduledoc """
  The Privacy Policy (`/polityka-prywatnosci`) as data, rendered by
  `FirmowidWeb.Landing.Components.LegalDocument`.

  The provider and recipient tables must say what the code does and match the
  integrations page (`FirmowidWeb.Landing.Utilities.Integrations`) and the
  sub-processor list in `FirmowidWeb.Landing.Utilities.DataProcessingTerms`: change
  them in the same pull request. Its date is the version of the legal texts
  (`Firmowid.Core.Terms.version/0`).
  """

  use Gettext, backend: Firmowid.Gettext

  alias FirmowidWeb.Landing.Components.LegalDocument

  @doc "The page title, also used as its heading."
  @spec title() :: String.t()
  def title, do: gettext("Privacy Policy")

  @doc "The page meta description."
  @spec description() :: String.t()
  def description,
    do:
      gettext(
        "Firmowid's Privacy Policy explains what personal data we process as a controller, for what purposes, for how long, and what rights you have."
      )

  @doc "The paragraph under the heading, with the date already formatted."
  @spec intro(String.t()) :: String.t()
  def intro(date), do: gettext("Firmowid's Privacy Policy. Last updated: %{date}.", date: date)

  @doc "The sections of the document."
  @spec sections() :: [LegalDocument.section()]
  def sections do
    [
      %{
        title: gettext("§1. Who is responsible for the data"),
        blocks: [
          {:ol,
           [
             gettext(
               "The controller of the data is Alergeek Ventures sp. z o.o., with its registered office in Kraków, ul. Władysława Syrokomli 24/10, 30-102 Kraków, KRS 0000874932, NIP 6793209719, REGON 387738728 (hereinafter “we”)."
             ),
             gettext(
               "Contact on personal data matters: kontakt@firmowid.pl or by post to the registered office address."
             ),
             gettext("We have not appointed a data protection officer."),
             gettext(
               "The policy applies to the firmowid.pl website and the Firmowid application operated by us. It does not apply to copies of Firmowid run by other entities on their own servers."
             )
           ]}
        ]
      },
      %{
        title: gettext("§2. Two roles: controller and processor"),
        blocks: [
          {:ol,
           [
             gettext(
               "We are the controller of the data of people who: visit the website, have an account in Firmowid, use the AI tools without an account, buy a plan, write to us or report illegal content. Sections §3 to §11 concern this."
             ),
             gettext(
               "We are the processor of the data that a company using Firmowid enters into the application: data of its counterparties, employees, collaborators and people shown in documents and transfers. That company is the controller of this data. We process it only on its instructions, on the basis of the Data Processing Terms, which are an annex to the Terms of Service."
             ),
             gettext(
               "If your data was entered into Firmowid by a company you work with, contact that company first about this data. We will pass on to that company any request sent to us."
             )
           ]}
        ]
      },
      %{
        title: gettext("§3. What data we process as a controller, why and on what basis"),
        blocks: [
          {:ol,
           [
             {:lead, gettext("Account and sign-in."),
              gettext(
                "E-mail address, password in hashed form, first and last name, profile photo, language, date of birth (if you provide it), the identifier of your Google, Facebook or Apple account if you use it to sign in, consents granted to AI apps, hashes of API keys. You can disconnect a Google, Facebook or Apple account in the settings; we then delete its identifier. Purpose: creating and maintaining the account. Basis: performance of a contract (Article 6(1)(b) GDPR)."
              )},
             {:lead, gettext("Organization and subscription."),
              gettext(
                "Company name, NIP, address, plan, payment history, invoicing data. We pass the company name, address, NIP and the owner's e-mail to Stripe as soon as the payment page is opened, even if the payment is not completed. Purpose: providing the service and billing. Basis: performance of a contract (point b) and tax and accounting obligations (point c)."
              )},
             {:lead, gettext("Technical data and security."),
              gettext(
                "IP address, browser and device type, sign-in time, session data, error logs. Purpose: operation of the service, protection against abuse, fixing failures. Basis: our legitimate interest (point f)."
              )},
             {:lead, gettext("Account-linked analytics (from the server)."),
              gettext(
                "Regardless of your choice in the cookie banner, our server sends PostHog information about the account: that it was created, that someone signed in and what they did in the application, for example issued an invoice or connected a bank. It contains the internal user number, e-mail address, company and role. The server also asks PostHog which features to enable for the account and sends the same data when doing so. The information does not include the content of invoices, counterparty data or the content of conversations with the assistant. This scope does not use cookies. Purpose: developing the service. Basis: our legitimate interest (point f). You may object."
              )},
             {:lead, gettext("Approximate location."),
              gettext(
                "PostHog determines the approximate location (country, region, city) from the IP address. Neither PostHog nor we store the IP address itself. Location is attached to events from the browser and to events that our server sends when you submit the registration form, sign in with Google, Facebook or Apple, create an account, sign in or connect an account. These server events have a location even after you click “Reject”: in that case the server passes your IP address to PostHog, and PostHog stores the location in your profile. Purpose: account security and registration statistics. Basis: our legitimate interest (point f). You may object."
              )},
             {:lead, gettext("Analytics in the browser."),
              gettext(
                "Before you make a choice in the banner, the browser sends anonymous events, without cookies, with a random identifier that is not stored. On the registration and sign-in pages, our server also sends anonymous events, unless analytics has been rejected. After you click “Accept”, we store analytics cookies and link browser events to the account. After you click “Reject”, the browser sends nothing. Basis: before the choice, our legitimate interest (point f); after acceptance, consent (point a). You may withdraw consent at any time."
              )},
             {:lead, gettext("Session recordings."),
              gettext(
                "We record only a signed-in company member in the application who has accepted analytics or has clicked to record the problem in the help form. Such a recording lasts until you finish it and is not available after you click “Reject”. We do not record public pages, registration or sign-in. In the recording, all text and form fields are masked, and images, icons and document previews are omitted. What is visible is the page layout, window size, clicks, scrolling and mouse movement, moments of typing (each character as an asterisk) and whether checkboxes are ticked. We store page addresses without record identifiers, search text and tokens. The recording ends when consent is withdrawn, on sign-out or on leaving the application. Basis: consent (point a)."
              )},
             {:lead, gettext("Error reports."),
              gettext(
                "We always send error reports from the server and from the browser to Sentry, regardless of your choice in the banner, with the internal user and company number. Sentry does not store the IP address, but it does store the country and city, determined from the address of our server or Cloudflare, not from yours. Once you accept analytics, the report also includes a short recording of the moment around the error, with the text masked. Purpose: operation and security of the service. Basis: our legitimate interest (point f), and for the recording, consent (point a)."
              )},
             {:lead, gettext("AI tools without an account."),
              gettext(
                "When you ask Firmowid through an AI app without an account, we receive what the app passes in the request (e.g. a NIP, invoice number, KSeF number, issue date) and the IP address it connects from. We do not store the content of requests and answers and do not use it for analytics. To limit abuse, we count requests per IP address; that count lives only in the server's memory, for a quarter of an hour or so at most. As with any visit, our server's error log and Cloudflare may record the IP address and the address of the request (§8 gives the periods). We send only the NIP to the VAT white list. Purpose: answering the question and protection against abuse. Basis: our legitimate interest (point f)."
              )},
             {:lead, gettext("Contact and support."),
              gettext(
                "E-mail address, content of messages and requests, including complaints. A message from the help form in the application goes to PostHog as a request that we answer by e-mail. It comes with the account e-mail address, the user identifier and role, the company name and plan, the status of the KSeF and bank account connections, the address of the page from which it was sent, browser details (type, window and screen size, language) and a link to the session recording, if one was running. Screenshots and files added to the message are stored by Firmowid, not by PostHog; in a screenshot, values entered in form fields are masked. Purpose: replying and handling the request. Basis: our legitimate interest (point f) or performance of a contract (point b)."
              )},
             {:lead, gettext("Our team's access to a customer account."),
              gettext(
                "For each access, we record the e-mail address of the team member and of the owner, the company, and the start and end of the access. During the access, we send nothing to PostHog and record nothing. Purpose: security and accountability of access to customer data. Basis: our legitimate interest (point f)."
              )},
             {:lead, gettext("Decisions on changes to the Terms of Service."),
              gettext(
                "When the owner of a company accepts or refuses new versions of the Terms of Service, the Data Processing Terms and the Privacy Policy on its behalf, we record who decided, for which company, on which version, the decision, its time, the IP address and the browser's identification (User-Agent). Purpose: proof of accepting the Terms of Service and establishing or defending claims. Basis: performance of a contract (point b) and our legitimate interest (point f)."
              )},
             {:lead, gettext("Service messages."),
              gettext(
                "We send to the account address the messages needed to use the service: address confirmation, password reset, information about plan limits, payments and changes to the terms of service. Basis: performance of a contract (point b)."
              )},
             {:lead, gettext("Marketing."),
              gettext("We send news only with consent (point a). Consent can be withdrawn in any message.")},
             {:lead, gettext("Reports of illegal content."),
              gettext("Data of the person reporting and the content of the report. Basis: legal obligation (point c).")},
             {:lead, gettext("Claims."),
              gettext("Data needed to establish, pursue or defend claims. Basis: our legitimate interest (point f).")}
           ]}
        ]
      },
      %{
        title: gettext("§4. Where we get data from and whether you must provide it"),
        blocks: [
          {:ol,
           [
             gettext(
               "You give us most of the data directly: during registration, in the settings and in correspondence."
             ),
             gettext(
               "We receive some data from others: from Google when you sign in with a Google account (e-mail address, first and last name, account identifier), from Facebook or Apple when you sign in with that provider's account (e-mail address, account identifier), from Stripe (payment status), from the organization administrator who invited you or added your data, and from public registers (VAT white list, KRS, CEIDG, GUS, VIES) when a company is checked by its NIP number."
             ),
             gettext(
               "Providing data is voluntary. Without an e-mail address, which you enter yourself or pass to us by signing in with a Google, Facebook or Apple account, you cannot create an account. Without company data, you cannot issue an invoice or buy a plan."
             )
           ]}
        ]
      },
      %{
        title: gettext("§5. AI features and no automated decisions"),
        blocks: [
          {:ol,
           [
             {:list,
              gettext(
                "AI features in Firmowid work through the models of OpenAI and Anthropic. We send requests to them directly or through OpenRouter, which passes each request on to the model's provider. They receive:"
              ),
              [
                gettext(
                  "the entire uploaded file when reading documents: cost invoices and receipts, employment contracts, employees' declarations and payroll documents (with PESEL number, salary and account number), business trip documents,"
                ),
                gettext(
                  "entry data when choosing a category in Analysis: the counterparty's name, its business activity from the register, invoice line items or payment reference, amount,"
                ),
                gettext("sales invoice line items from the last year when suggesting line items,"),
                gettext(
                  "counterparty data when tidying it up, including the first name, last name and address of a private individual,"
                ),
                gettext("a company's name, country and NIP when searching for its website and seller name,"),
                gettext("cost invoice line items when creating its description,"),
                gettext("the conversation with the assistant in the application and the data that the assistant reads.")
              ]},
             gettext(
               "The providers receive only the data needed for the given action and do not train their models on it. OpenAI and Anthropic keep the data for at most 30 days in logs they maintain to detect abuse, unless longer retention is required by law or a request breaks their usage policies, and in a cache for up to 24 hours. OpenRouter does not store the content of requests and answers, only data about the request itself: model, number of tokens, cost and time. When the model searches for something on the internet (only about companies, never about private individuals), the query goes to the search engines that the model's provider uses, under their terms; we do not know how long they keep it."
             ),
             gettext(
               "Matching transfers to invoices is done by our own program on our server. Nothing leaves it in the process."
             ),
             gettext(
               "Conversations with the assistant are stored in Firmowid and only their author can see them. They disappear together with the account or the organization."
             ),
             gettext(
               "Once the assistant's memory is enabled for you, the assistant remembers your earlier conversations in the organization. When a conversation pauses, a model describes it in short notes: what you asked about, what you decided, the assistant's advice and your response, counterparties, periods, amounts, open matters and your preferences. The assistant reads these notes in your later conversations and may look up the conversation they come from. Only your assistant uses them. The notes disappear together with the conversation they come from, the account or the organization. Purpose: answering with the context of earlier conversations. Basis: performance of a contract (point b)."
             ),
             gettext(
               "About the use of the assistant, we store statistical data: model, number of tokens, cost, time and result. Without questions, answers or data from tools."
             ),
             gettext("We do not allow providers to train general-purpose models on data from Firmowid."),
             gettext(
               "We do not make decisions about you that are based solely on automated processing and that produce legal effects or similarly significant effects. AI results are proposals that a human approves."
             )
           ]}
        ]
      },
      %{
        title: gettext("§6. Who we share data with"),
        blocks: [
          {:p,
           gettext(
             "Providers that process data on our behalf. The table in the Data Processing Terms gives the addresses, the scope of data and the basis for transfers to the USA."
           )},
          {:table, [gettext("Provider"), gettext("Purpose"), gettext("Where the data is")],
           [
             [
               "OVH Sp. z o.o.",
               gettext("servers, database, files, backups"),
               gettext("Poland (Warsaw)")
             ],
             ["OpenAI Ireland Ltd", gettext("AI features (§5)"), gettext("USA")],
             ["Anthropic Ireland, Limited", gettext("AI features (§5)"), gettext("USA")],
             ["OpenRouter, Inc.", gettext("passing requests to AI models (§5)"), gettext("USA")],
             ["Stripe Payments Europe, Limited", gettext("plan payments"), gettext("EU and USA")],
             [
               "Resend (Plus Five Five, Inc.)",
               gettext("sending e-mails, including invoices to buyers"),
               gettext("USA")
             ],
             [
               "Sentry (Functional Software, Inc.)",
               gettext("error reports and technical logs"),
               gettext("EU")
             ],
             ["PostHog Inc.", gettext("analytics, session recordings, help form"), gettext("EU")],
             [
               "Cloudflare, Inc.",
               gettext("proxy through which all traffic to the application passes"),
               gettext("servers worldwide")
             ]
           ]},
          {:p, gettext("Recipients that are separate controllers and act under their own terms:")},
          {:table, [gettext("Recipient"), gettext("When they receive data"), gettext("What data")],
           [
             [
               gettext("Head of the National Revenue Administration (KSeF)"),
               gettext("when the organization issues or downloads invoices"),
               gettext("every issued invoice in full, authentication data")
             ],
             [
               gettext("Public registers: VAT white list, KRS, CEIDG, GUS, VIES"),
               gettext(
                 "when a user checks a company, or an account before paying, when someone without an account asks about a company, when we save a counterparty, before an invoice is issued and weekly in the background"
               ),
               gettext(
                 "company numbers (NIP, KRS, EU VAT number) and, when an account is checked before paying, also that account's number (the VAT white list only)"
               )
             ],
             [
               gettext("NBP and Open Exchange Rates"),
               gettext("when an amount has to be converted from another currency"),
               gettext("only the currency and date")
             ],
             [
               gettext("GoCardless SAS, Paris (Open Banking provider, supervised by ACPR)"),
               gettext(
                 "when a user connects a bank account; it retrieves the data from the bank on the basis of the user's consent and passes it to us"
               ),
               gettext("account number, owner, transfers")
             ],
             [
               "Google Ireland Limited",
               gettext(
                 "when you sign in with a Google account; when the counterparty list shows a company's website icon"
               ),
               gettext(
                 "at sign-in Google passes us your e-mail, name, photo and account identifier; for an icon we send only the website address"
               )
             ],
             [
               "Meta Platforms Ireland Limited (Facebook)",
               gettext("when you sign in with a Facebook account or connect it in the settings"),
               gettext("Facebook passes us your e-mail address and account identifier, and learns that you use Firmowid")
             ],
             [
               "Apple Distribution International Limited",
               gettext(
                 "when you sign in with an Apple account or connect it in the settings; when we write to a relay address that hides your e-mail address (“Hide My Email”)"
               ),
               gettext(
                 "Apple passes us your e-mail address, or a relay address that hides it, and your account identifier, and learns that you use Firmowid; it forwards the messages we send to a relay address"
               )
             ],
             [
               gettext("Provider of the AI app chosen by the user, e.g. OpenAI (ChatGPT), Anthropic (Claude), Cursor"),
               gettext("when a user connects an AI app via MCP, or someone asks through it without an account"),
               gettext(
                 "results of the tools the app uses, within the user's permissions; for a question asked without an account, only the answer to it, with no data stored in Firmowid"
               )
             ],
             [
               gettext("A program to which someone has given an API key"),
               gettext("when the program calls the API"),
               gettext("company data within the scope of the key's role")
             ],
             [
               gettext("Stripe as an integration provider, when a company connects its own Stripe account"),
               gettext("after the account is connected"),
               gettext("we read payments, refunds and buyer data from it; we change nothing there")
             ],
             [
               gettext("Recipients of invoices and reminders"),
               gettext("when the application sends an invoice by e-mail or someone shares a link"),
               gettext("the content of the invoice")
             ]
           ]},
          {:p,
           gettext(
             "The AI app provider and the program with an API key do not process data on our behalf. What they do with the data is determined by the terms the user accepted with them or by the decision of whoever handed over the key."
           )},
          {:p,
           gettext(
             "We may also share data with our advisers (accounting, lawyer), who are bound by confidentiality, and with state authorities when the law requires it."
           )},
          {:p, gettext("We do not sell data and do not share it with advertisers.")}
        ]
      },
      %{
        title: gettext("§7. Transfers of data outside the European Economic Area"),
        blocks: [
          {:ol,
           [
             gettext("The application's servers, database and files are in Poland (Warsaw)."),
             gettext(
               "Some of the providers listed in §6 are US companies or store data there. We transfer data to OpenAI, Anthropic and OpenRouter on the basis of the European Commission's standard contractual clauses. We transfer data to Resend on the basis of standard contractual clauses. To the other US companies, on the basis of the Commission's decision on the EU-U.S. Data Privacy Framework (DPF) program, which they have joined. The Irish company Apple Distribution International transfers data outside the EEA on the basis of standard contractual clauses. Sentry and PostHog store our data in the EU, but as US companies they have also joined the DPF."
             ),
             gettext(
               "Cloudflare routes traffic through servers in many countries. Where data goes outside the EEA to a country other than the USA, the transfer is based on standard contractual clauses."
             ),
             gettext("You can obtain a copy of the standard contractual clauses by writing to kontakt@firmowid.pl."),
             gettext(
               "When you connect Firmowid to an AI app or an integration, the data goes to the provider you chose, under its terms. This may mean a transfer outside the EEA."
             )
           ]}
        ]
      },
      %{
        title: gettext("§8. How long we keep data"),
        blocks: [
          {:table, [gettext("Type of data"), gettext("Period")],
           [
             [
               gettext("Account and organization data"),
               gettext("for as long as you use the service; after the account is deleted, up to 30 days")
             ],
             [
               gettext("Subscription invoices and billing data"),
               gettext("5 years from the end of the year in which the tax obligation arose")
             ],
             [
               gettext("Error reports and recordings around an error (Sentry)"),
               gettext("90 days")
             ],
             [gettext("Technical logs (Sentry)"), gettext("30 days")],
             [
               gettext(
                 "Server error log (IP address, address of the request, browser identification; written when a request fails)"
               ),
               gettext("up to 30 days")
             ],
             [
               gettext("Cloudflare (IP address and address of the request, for traffic statistics and protection)"),
               gettext("up to 31 days")
             ],
             [
               gettext("Requests to the AI tools without an account"),
               gettext(
                 "we do not keep the content; the count of requests per IP address in the server's memory, for a quarter of an hour or so at most"
               )
             ],
             [
               gettext("Analytics events, including anonymous ones (PostHog)"),
               gettext("7 years")
             ],
             [gettext("Session recordings (PostHog)"), gettext("30 days")],
             [gettext("Analytics cookies"), gettext("until consent is withdrawn")],
             [
               gettext("Data sent to AI providers"),
               gettext(
                 "at most 30 days at OpenAI and Anthropic, in logs for detecting abuse; OpenRouter does not store their content"
               )
             ],
             [
               gettext("Record of our team's access to a customer account"),
               gettext(
                 "as long as the company is in Firmowid; the e-mail addresses of the team member and of the owner remain in the record even after their accounts are deleted"
               )
             ],
             [
               gettext("The assistant's notes on earlier conversations"),
               gettext("as long as the conversation they come from")
             ],
             [
               gettext("Decisions on changes to the Terms of Service"),
               gettext("as long as the company is in Firmowid")
             ],
             [
               gettext("Messages from the help form in the application (PostHog)"),
               gettext("7 years")
             ],
             [
               gettext("Screenshots and files from the help form"),
               gettext("as long as the company is in Firmowid")
             ],
             [
               gettext("Support requests and complaints sent by e-mail"),
               gettext("2 years from the closing of the case")
             ],
             [
               gettext("Reports of illegal content"),
               gettext("until the case is closed and for the period required by law")
             ],
             [gettext("Data needed for claims"), gettext("until the claims become time-barred")],
             [gettext("Backups"), gettext("up to 30 days from the deletion of the source data")]
           ]},
          {:p,
           gettext(
             "After an account or organization is deleted, the data disappears from the application immediately, and backups of the database and files still exist for up to 30 days. When an account is deleted by a person who was an employee in someone else's company, their employee data (first and last name, contact details, account number, addresses, working time, leave, business trips, contracts, salaries) remains in that company, because that company is its controller. We delete in full the companies of which that person was the owner. Traces may remain in providers' logs (PostHog, Resend, Sentry) for their standard retention period. We cannot delete data that has been sent to KSeF, a bank, an AI app or an integration provider."
           )}
        ]
      },
      %{
        title: gettext("§9. Your rights"),
        blocks: [
          {:ol,
           [
             gettext(
               "You have the right to: access your data and obtain a copy (Article 15 GDPR), rectification (Article 16), erasure (Article 17), restriction of processing (Article 18), data portability (Article 20) and to object to processing based on our legitimate interest (Article 21)."
             ),
             gettext(
               "You may withdraw consent at any time. This does not affect processing carried out before the withdrawal."
             ),
             gettext(
               "Write to kontakt@firmowid.pl. We reply within one month. In complex cases, we may extend the deadline by two months, and we will let you know."
             ),
             gettext(
               "You may lodge a complaint with the President of the Personal Data Protection Office (Prezes Urzędu Ochrony Danych Osobowych), ul. Stawki 2, 00-193 Warszawa."
             )
           ]}
        ]
      },
      %{
        title: gettext("§10. Cookies and similar technologies"),
        blocks: [
          {:ol,
           [
             {:lead, gettext("Necessary."),
              gettext(
                "They maintain the sign-in session, protect against CSRF attacks and remember the language. They also include the “remember me” cookie, valid for 30 days, which lets you avoid signing in on every visit. They do not require consent."
              )},
             {:lead, gettext("Consent preference (cookie_consent)."),
              gettext("Remembers your choice in the banner. Validity: 1 year.")},
             {:lead, gettext("Analytics (PostHog)."),
              gettext(
                "We store them only after you click “Accept”. Before you make a choice, the browser sends anonymous events without storing anything on the device and without linking the browser to the account. Choosing “Reject” turns off analytics in the browser. It does not turn off the account events sent by our server (§3(4) and (5))."
              )},
             {:lead, gettext("Error monitoring (Sentry)."),
              gettext(
                "It always runs, because it serves the reliability and security of the service. It does not store cookies. We turn on the recording of the moment around an error only after consent."
              )},
             gettext("You can change your choice at any time using the “Cookie settings” link in the page footer."),
             gettext("We do not use advertising cookies or advertising network pixels.")
           ]}
        ]
      },
      %{
        title: gettext("§11. Public invoice link"),
        blocks: [
          {:ol,
           [
             gettext(
               "A sales invoice can be shared via a link at which anyone who has it will see the invoice and download the PDF without signing in. The link is created when you click “Copy link”, and also when the application sends the buyer an e-mail with the invoice or a payment reminder."
             ),
             gettext(
               "The link does not expire on its own. A person who can edit invoices can revoke it. The old address then stops working, including in e-mails already sent. The next copy or e-mail creates a new link. Send the link only to the invoice recipient."
             ),
             gettext("AI apps and the API do not receive the link address.")
           ]}
        ]
      },
      %{
        title: gettext("§12. Security"),
        blocks: [
          {:ol,
           [
             gettext("Connections to Firmowid are encrypted (HTTPS)."),
             gettext(
               "We store passwords as Argon2 hashes and API keys as SHA-256 hashes. Neither a password nor a key can be read from them."
             ),
             gettext("Access to data in an organization depends on the user's role."),
             gettext("We do not store bank sign-in credentials or full payment card data."),
             gettext(
               "On our team, only people who have been granted permission have access to customer data, and we record every access to a customer account. The rules are described in the Terms of Service, §21(8) and (9)."
             )
           ]}
        ]
      },
      %{
        title: gettext("§13. Changes to the policy"),
        blocks: [
          {:ol,
           [
             gettext(
               "The current version is always available at firmowid.pl/polityka-prywatnosci, with the date of the last update."
             ),
             gettext(
               "We inform you of significant changes by e-mail or by a message in the application before they take effect."
             )
           ]}
        ]
      }
    ]
  end
end
