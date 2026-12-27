defmodule FirmowidWeb.Landing.Utilities.TermsOfService do
  @moduledoc """
  The Terms of Service (`/regulamin`) as data, rendered by
  `FirmowidWeb.Landing.Components.LegalDocument`. The Data Processing Terms
  (`FirmowidWeb.Landing.Utilities.DataProcessingTerms`) are its annex.

  The date in the intro is the version of the legal texts
  (`Firmowid.Core.Terms.version/0`), the day the text takes effect. Bump the version
  whenever this text changes.
  """

  use Gettext, backend: Firmowid.Gettext

  alias FirmowidWeb.Landing.Components.LegalDocument

  @doc "The page title, also used as its heading."
  @spec title() :: String.t()
  def title, do: gettext("Terms of Service")

  @doc "The page meta description."
  @spec description() :: String.t()
  def description,
    do:
      gettext(
        "Firmowid's Terms of Service set out the rules for using the service, the plans and payments, and the rights and obligations of the Service Provider and customers."
      )

  @doc "The paragraph under the heading, with the date already formatted."
  @spec intro(String.t()) :: String.t()
  def intro(date), do: gettext("Terms of Service of the Firmowid service. In force from %{date}.", date: date)

  @doc "The sections of the document."
  @spec sections() :: [LegalDocument.section()]
  def sections do
    [
      %{
        title: gettext("§1. Definitions"),
        blocks: [
          {:ol,
           [
             {:lead, gettext("Service Provider:"),
              gettext(
                "Alergeek Ventures sp. z o.o. with its registered office in Kraków, ul. Władysława Syrokomli 24/10, 30-102 Kraków, KRS 0000874932, NIP 6793209719, REGON 387738728. Contact: kontakt@firmowid.pl."
              )},
             {:lead, gettext("Service or Firmowid:"),
              gettext(
                "the web application available at firmowid.pl, together with the MCP server, API and plugins, in the version operated by the Service Provider."
              )},
             {:lead, gettext("Customer:"),
              gettext(
                "an entrepreneur or another organizational unit for which an Organization has been created and with which the Agreement has been concluded."
              )},
             {:lead, gettext("Organization:"),
              gettext("a separate space in the Service for one of the Customer's companies.")},
             {:lead, gettext("Owner:"),
              gettext(
                "the person who created the Organization or to whom ownership has been transferred under §5. The Owner acts on behalf of the Customer. The Owner is one of the Organization's administrators."
              )},
             {:lead, gettext("User:"),
              gettext(
                "any person who has an Account. Within an Organization, a User has one of the roles: administrator, accounting, invoicing, employee."
              )},
             {:lead, gettext("Account:"), gettext("a User's individual access to the Service.")},
             {:lead, gettext("Agreement:"),
              gettext(
                "the agreement for the provision of services by electronic means concluded between the Service Provider and the Customer on the basis of the Terms of Service."
              )},
             {:lead, gettext("Plan:"),
              gettext("a scope of features and limits. Plans and prices are described in the Price List.")},
             {:lead, gettext("Subscription:"), gettext("the fee for a paid Plan for a Billing Period.")},
             {:lead, gettext("Billing Period:"), gettext("a month or a year, depending on the Customer's choice.")},
             {:lead, gettext("Trial Period:"), gettext("a free period of using a paid Plan, described in §12.")},
             {:lead, gettext("Price List:"), gettext("the page firmowid.pl/cennik.")},
             {:lead, gettext("Customer Data:"),
              gettext(
                "all data, documents and files entered into the Service by the Customer and its Users or retrieved at their instruction, for example from KSeF, a bank or an Integration."
              )},
             {:lead, gettext("KSeF:"),
              gettext("the National e-Invoice System (Krajowy System e-Faktur) operated by the Ministry of Finance.")},
             {:lead, gettext("AI Features:"),
              gettext("features of the Service that use artificial intelligence models, described in §9.")},
             {:lead, gettext("AI App:"),
              gettext(
                "an external program or AI assistant that a User connects to the Service through the MCP server or a plugin, for example ChatGPT, Claude or Cursor."
              )},
             {:lead, gettext("Integration:"),
              gettext(
                "a connection between the Service and another provider's service that the Customer enables, for example Stripe."
              )},
             {:lead, gettext("Promotion:"),
              gettext("a temporary or individual offer of the Service Provider, including a discount code.")},
             {:lead, gettext("Privacy Policy:"), gettext("the document available at firmowid.pl/polityka-prywatnosci.")},
             {:lead, gettext("Data Processing Terms:"),
              gettext(
                "the annex to the Terms of Service describing the entrustment of personal data processing, available at firmowid.pl/zasady-powierzenia."
              )}
           ]}
        ]
      },
      %{
        title: gettext("§2. General provisions"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Terms of Service set out the rules for using the Service. They are terms and conditions within the meaning of Article 8 of the Polish Act on Providing Services by Electronic Means."
             ),
             gettext(
               "The Service is intended exclusively for entrepreneurs and other entities that use it in connection with their business or professional activity. The Service is not intended for consumers."
             ),
             gettext("A person who creates an Organization declares that they may act on behalf of the Customer."),
             gettext(
               "Firmowid is a tool for running a company. It is not an accounting office. The Service Provider does not provide tax, accounting, legal or HR advice."
             ),
             gettext(
               "Firmowid's code is public under the AGPL-3.0 license. The Terms of Service apply only to the version operated by the Service Provider at firmowid.pl. Anyone who runs Firmowid on their own server does so under the terms of the license and at their own risk."
             ),
             gettext(
               "The Terms of Service are available free of charge at firmowid.pl/regulamin, in a form that can be saved and printed."
             )
           ]}
        ]
      },
      %{
        title: gettext("§3. Technical requirements"),
        blocks: [
          {:ol,
           [
             gettext(
               "To use the Service you need: a device with internet access, a current version of the Chrome, Firefox, Safari or Edge browser with JavaScript and cookies enabled, and an active e-mail address."
             ),
             gettext(
               "Some features additionally require: authorization in KSeF, an account at a bank supported by the Open Banking provider, an account with an AI App provider or an account with an Integration provider."
             ),
             gettext("The User takes care of the security of their device, password and e-mail inbox."),
             gettext(
               "Using services provided by electronic means carries the risks typical of the internet: theft of login details (phishing), malicious software and takeover of an Account or e-mail inbox. To limit them, the User should keep the system and browser up to date, use antivirus software and a unique password, and check that the address of the page is firmowid.pl before logging in."
             )
           ]}
        ]
      },
      %{
        title: gettext("§4. Account and conclusion of the Agreement"),
        blocks: [
          {:ol,
           [
             gettext(
               "An Account may be created by an adult, by providing an e-mail address and setting a password, by entering a code sent to their e-mail address, or by signing in with a Google, Facebook or Apple account."
             ),
             gettext(
               "By creating an Account, the person accepts the Terms of Service and confirms that they have read the Privacy Policy. The Service Provider records with the Account the date of acceptance and the versions of the Terms of Service and the Privacy Policy."
             ),
             gettext(
               "The Agreement with the Customer is concluded when the Organization is created. It is concluded for an indefinite period."
             ),
             gettext(
               "A User invited to an Organization uses the Service in the name and on behalf of the Customer. Such a User pays no fees and does not conclude a separate agreement for a paid Plan with the Service Provider. The Customer is responsible for whom it invites, including for consenting to the use of the Service by a minor, if it invites one."
             ),
             gettext("The User provides true data and updates it when it changes."),
             gettext(
               "The User does not share their password with other persons. Each person should have their own Account. An Account created with only a code sent by e-mail or by signing in with a Google, Facebook or Apple account has no password. The User may set one using the “Forgot your password?” link on the sign-in page; they then receive an e-mail with a link to set the password."
             ),
             gettext("Actions performed after signing in to an Account are deemed to be actions of that User."),
             gettext(
               "The User promptly notifies the Service Provider of any suspicion that an unauthorized person has access to the Account."
             )
           ]}
        ]
      },
      %{
        title: gettext("§5. Organization, roles and Users"),
        blocks: [
          {:ol,
           [
             gettext(
               "After creating an Account, the User creates an Organization or joins an existing one by invitation."
             ),
             gettext("One Account may belong to several Organizations."),
             gettext(
               "An administrator assigns roles to the other Users. The role determines what a User sees and what they can do."
             ),
             gettext(
               "The Customer is responsible for whom it gives access to the Organization and which roles it assigns."
             ),
             gettext("The Customer is responsible for the actions of its Users as for its own."),
             gettext(
               "The Organization's data belongs to the Customer, also when it was entered by an employee or collaborator."
             ),
             gettext(
               "An Organization has one Owner. At the request of the Owner sent from their Account's address to kontakt@firmowid.pl, the Service Provider transfers ownership to another administrator of that Organization."
             ),
             gettext(
               "If the Owner cannot or will not transfer ownership, and the Customer demonstrates the right to represent the company, for example with an extract from KRS or CEIDG, the Service Provider transfers ownership to the administrator indicated. Before doing so, it informs the Owner by e-mail and waits 7 days for a reply."
             ),
             gettext(
               "The Customer should designate as Owner a person who can act on behalf of the company for a longer period."
             )
           ]}
        ]
      },
      %{
        title: gettext("§6. Scope of the Service"),
        blocks: [
          {:ol,
           [
             {:list, gettext("The Service includes in particular:"),
              [
                gettext("issuing, correcting and storing sales invoices and sending them to KSeF,"),
                gettext(
                  "retrieving purchase invoices from KSeF and adding documents from a file, with data extraction (OCR),"
                ),
                gettext(
                  "sending invoices and payment reminders by e-mail to counterparties and sharing an invoice via a link,"
                ),
                gettext("viewing bank accounts through Open Banking and matching transfers to invoices,"),
                gettext("working time records, projects and project profitability,"),
                gettext("team management: roles, leave, contracts, documents, business trips and salaries,"),
                gettext("analysis of revenue and costs and forecasts of taxes and social security contributions,"),
                gettext("a counterparty database with checks in public registers,"),
                gettext("an AI assistant in the application,"),
                gettext("the MCP server, plugins for AI Apps and a public API,"),
                gettext("Integrations with other providers' services.")
              ]},
             gettext("The scope of features depends on the Plan. The current scope is described in the Price List."),
             gettext(
               "The Service Provider develops the Service. It may add, change and withdraw features on the terms set out in §17."
             ),
             gettext(
               "The Service does not include keeping books or tax records or filing returns on behalf of the Customer."
             ),
             {:list,
              gettext(
                "A sales invoice can be shared via a public link. Anyone who has the link can view the invoice and download the PDF without signing in. Corrections open under the link of the original invoice. The link is created when:"
              ),
              [
                gettext("a person with the right to edit invoices clicks “Copy link” on the invoice screen,"),
                gettext("the Service sends the buyer an e-mail with the invoice,"),
                gettext("the Service sends the buyer a payment reminder.")
              ]},
             gettext(
               "A person with the right to edit invoices may revoke the link on the invoice screen. The old address then stops working immediately, also in e-mails already sent and for corrections. The next copying of the link or an e-mail with the invoice or a reminder creates a new link."
             )
           ]}
        ]
      },
      %{
        title: gettext("§7. KSeF"),
        blocks: [
          {:ol,
           [
             gettext(
               "The connection to KSeF is set up by an administrator of the Organization in the application, using one of the methods available in the settings."
             ),
             gettext(
               "By connecting the Organization to KSeF, the Customer authorizes the Service Provider to technically send and retrieve invoices on its behalf, within the scope of the permissions granted in KSeF."
             ),
             gettext(
               "The Service Provider stores the KSeF login credentials, that is the token or the certificate with the private key, in encrypted form. It uses them only for KSeF operations ordered by the Customer. With the Trusted Profile (Profil Zaufany) method, the Service generates a KSeF certificate and a key pair on behalf of the Customer. The Service itself renews every KSeF certificate, including one uploaded by the Customer: 30 days before it expires, it issues a new certificate and from then on uses the new one."
             ),
             gettext(
               "The KSeF login credentials are not passed to the assistant, AI Apps or the API. They are deleted when KSeF is disconnected or the Organization is deleted."
             ),
             gettext(
               "The Customer is responsible for having the right to act in KSeF on behalf of the entity it connects, and for the content of the invoices sent."
             ),
             gettext(
               "An invoice is issued in KSeF only when KSeF assigns it a number. Saving an invoice in the Service or submitting it for sending does not mean it has been accepted by KSeF."
             ),
             gettext(
               "KSeF is a system of the Ministry of Finance. The Service Provider is not liable for its availability, speed, errors or changes, or for an invoice being rejected for reasons attributable to KSeF or to the Customer's data."
             ),
             gettext(
               "When KSeF does not respond, the Service retries sending. An administrator may enable offline24 mode for the Organization. The invoice is then issued immediately, and the Service itself sends it to KSeF later. The Customer is responsible for using offline mode in accordance with the law."
             ),
             gettext(
               "The Customer may at any time disconnect KSeF in the settings or revoke the permissions directly in KSeF."
             )
           ]}
        ]
      },
      %{
        title: gettext("§8. Bank accounts"),
        blocks: [
          {:ol,
           [
             gettext(
               "Access to account information is provided by a licensed payment service provider named in the Privacy Policy. The Customer gives consent at its bank and with that provider, on their terms."
             ),
             gettext(
               "Access is read-only. The Service does not initiate payments and does not store bank login credentials."
             ),
             gettext(
               "The bank consent expires after the time set by the bank. After that time the Customer must renew it."
             ),
             gettext(
               "The Service Provider is not liable for interruptions, delays and gaps in data on the side of the bank or the Open Banking provider."
             ),
             gettext(
               "Matches of transfers to invoices are suggestions. The Service links automatically only matches of very high confidence. The Customer may change any match and is responsible for the final state of settlements."
             )
           ]}
        ]
      },
      %{
        title: gettext("§9. AI Features"),
        blocks: [
          {:ol,
           [
             gettext(
               "AI Features include in particular: the assistant in the application, reading data from documents, creating descriptions of cost invoices and display names of sellers, cleaning up counterparty data, finding a counterparty's website, assigning categories in Analysis and suggesting invoice line items. Matching transfers to invoices is not an AI Feature: it is done by the Service Provider's own program on its server."
             ),
             gettext(
               "The results of AI Features may be incorrect, incomplete or out of date. The Customer checks them before use, especially before issuing a document, making a payment or making a tax or HR decision."
             ),
             gettext(
               "The assistant in the application asks for consent before every save. The User approves the change, and before an invoice is sent to KSeF the User sees it in a preview and confirms it personally. AI Apps connected from outside operate on the terms set out in §10."
             ),
             gettext(
               "Once memory is enabled in the Organization, the assistant in the application remembers the User's earlier conversations in it: it keeps short notes on their topics and reads them in later conversations. The notes may be out of date, so the assistant checks the current data before relying on them."
             ),
             gettext("An action approved by the User is an action of the User."),
             gettext(
               "The results of AI Features, analyses, forecasts of taxes and contributions, and salary calculations are for support only. They are not tax, accounting, legal or HR advice."
             ),
             gettext(
               "AI Features use the services of the providers listed in the Data Processing Terms. The Service Provider does not use Customer Data to train general-purpose models and does not allow its providers to do so."
             ),
             gettext(
               "The Service Provider may set limits on the use of AI Features, for example the number of documents read per month. The limits are given in the Price List."
             ),
             gettext(
               "The User does not use AI Features to create unlawful content or to attempt to circumvent the Service's security measures."
             )
           ]}
        ]
      },
      %{
        title: gettext("§10. MCP, plugins and API"),
        blocks: [
          {:ol,
           [
             gettext(
               "The User may connect the Service to an AI App through the MCP server or a plugin. The connection requires the User's consent on the authorization screen and applies to the selected Organization."
             ),
             gettext(
               "An AI App operates with the permissions of the User who connected it. Actions it performs in the Service are deemed to be actions of that User."
             ),
             {:list,
              gettext(
                "Issuing an invoice or a correction through an AI App always requires the User's click in the preview. Without additional confirmation, at the User's instruction given in that app, the AI App may:"
              ),
              [
                gettext("record and change the User's own working time,"),
                gettext("submit the User's leave request,"),
                gettext("change the User's profile, including the account number and addresses,"),
                gettext(
                  "create and change a draft sales invoice, including the buyer's e-mail address and whether the invoice is to be sent to the buyer,"
                ),
                gettext("add an internal note to an invoice or a transfer,"),
                gettext("assign a counterparty to an invoice,"),
                gettext(
                  "link or unlink a transfer with an invoice, a salary or an expected payment, and restore a skipped transfer for matching,"
                ),
                gettext("set the category and tags of an entry in Analysis.")
              ],
              gettext(
                "An AI App does not delete anything. The User connects only trusted AI Apps and checks what they do."
              )},
             gettext(
               "The provider of an AI App is not a subcontractor of the Service Provider. Data that the User shares with an AI App is processed by its provider on its own terms. The provider may store it, transfer it outside the European Economic Area or use it to train models, depending on its policies and account settings. The Customer checks these terms itself and is responsible for the legal basis for such sharing."
             ),
             gettext(
               "Each User sees their connected AI Apps in the settings (Integrations, AI assistants) and may disconnect any of them. Disconnection takes effect immediately and applies to one Organization. AI Apps are also disconnected by a password change or reset, leaving the Organization and deleting the Account. Disconnection works for the future: it does not delete data already passed to the AI App provider and does not reverse actions already performed."
             ),
             gettext("An AI App does not receive the address of an invoice's public link."),
             gettext(
               "The public API works on the basis of API keys. A personal key works with the role of the person who created it and stops working when that person leaves the Organization, changes their password or deletes their Account. A company key works with the role assigned by an administrator."
             ),
             gettext(
               "An API key is secret. The Customer stores it securely, does not place it in public code and revokes it if it may have leaked. Actions performed using the key are deemed to be actions of the Customer."
             ),
             gettext(
               "API calls are executed without additional confirmation, including issuing an invoice. The Customer is responsible for the correctness of the system that calls the API."
             ),
             gettext(
               "The Service Provider may limit the number and frequency of MCP and API calls when needed for the stability or security of the Service."
             ),
             gettext(
               "The Service Provider may suspend the access of an AI App or an API key when the connection disrupts the operation of the Service, threatens data security or is used in breach of the Terms of Service. It informs the Customer of the suspension and its reason, unless this would threaten security."
             ),
             gettext("The Service Provider is not liable for the operation, availability or responses of AI Apps.")
           ]}
        ]
      },
      %{
        title: gettext("§11. Integrations"),
        blocks: [
          {:ol,
           [
             gettext(
               "Integrations are optional. They are enabled and disabled by an administrator of the Organization in the settings."
             ),
             gettext(
               "The current list of Integrations, the scope of data and the providers are described at firmowid.pl/integracje. Adding a new Integration to the list is not an amendment to the Terms of Service."
             ),
             gettext(
               "By enabling an Integration, the Customer instructs the Service Provider to retrieve data from the provider's service or to pass data to it to the extent described for that Integration. This is a documented instruction within the meaning of the Data Processing Terms."
             ),
             gettext(
               "The Integration provider is the Customer's provider. The Customer uses its service under its own agreement with that provider and complies with its terms."
             ),
             gettext(
               "The Customer warrants that it has the right to connect the given account and to share the data that passes through it."
             ),
             gettext(
               "Documents created automatically by an Integration, for example invoices for Stripe payments sent to KSeF, are created on the basis of data from the provider and the Customer's settings. The Customer checks these settings and is responsible for the documents. Cases that the Service cannot settle unambiguously are passed on for manual handling."
             ),
             gettext(
               "The Service Provider is not liable for availability, errors and changes on the side of the Integration provider, including changes to its API, pricing and terms."
             ),
             gettext(
               "The Service Provider may change or disable an Integration when the provider changes its terms or when security or the law requires it. It gives at least 14 days' notice of a planned disabling, unless the reason does not allow it."
             ),
             gettext(
               "Disabling an Integration stops further data exchange. It does not delete documents already created in the Service or data previously passed to the provider."
             ),
             gettext(
               "Some Integrations may have additional terms. The Customer sees them before enabling the Integration."
             )
           ]}
        ]
      },
      %{
        title: gettext("§12. Plans, Trial Period and limits"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service is available on the Free Plan and on paid Plans. The scope, limits and prices are given in the Price List."
             ),
             gettext(
               "The Free Plan is free of charge with no time limit. The Service Provider may change its scope on the terms set out in §24."
             ),
             gettext(
               "An Organization's first purchase of a paid Plan begins with a Trial Period lasting 60 days. An Organization is entitled to the Trial Period only once."
             ),
             gettext(
               "During the Trial Period, the Customer may cancel at any time free of charge. If the Customer does not cancel before the end of the Trial Period, the first Subscription fee will be charged to the card provided. The payment operator sends a reminder of the end of the Trial Period 7 days before it ends."
             ),
             gettext(
               "Plan limits concern in particular the number of Users, banks with synchronization, active projects and documents read by OCR."
             ),
             gettext(
               "When an Organization exceeds a Plan limit, the administrators receive an e-mail with a deadline for a decision. The Customer may choose a higher Plan or indicate what should remain enabled."
             ),
             gettext(
               "If the Customer does not decide within 7 days of that deadline, the Service will disable the newest items above the limit. Disabling does not delete anything: people and projects are moved to the archive, and disabled banks stop synchronizing. After switching to a higher Plan, the disabled items come back."
             ),
             gettext(
               "Features not available in the Plan are blocked for new actions. The Customer retains access to view the data it already has."
             ),
             gettext(
               "The Service Provider may run Promotions. Their terms are given with the Promotion or provided to the Customer in documentary form. In the matters they govern, they take precedence over the Terms of Service and the Price List."
             )
           ]}
        ]
      },
      %{
        title: gettext("§13. Payments and invoices"),
        blocks: [
          {:ol,
           [
             gettext(
               "Prices in the Price List are net prices in Polish zloty. VAT at the applicable rate is added to the price."
             ),
             gettext("The Subscription is payable in advance for the Billing Period, by payment card."),
             gettext(
               "Payments are handled by the payment operator Stripe Payments Europe, Limited. The Customer enters the card details with the operator. The Service Provider does not store full payment card details."
             ),
             gettext(
               "The Subscription renews automatically for the next Billing Period, and the fee is charged to the saved payment method until the Customer cancels."
             ),
             gettext("By purchasing a Plan, the Customer agrees to recurring charges in accordance with paragraph 4."),
             gettext(
               "After each payment, including an additional payment when switching to a higher Plan, the Service Provider issues an invoice in KSeF to the details provided at purchase. The Customer is responsible for the correctness of these details."
             ),
             gettext(
               "The payment method, Plan changes and cancellation are managed by any administrator of the Organization in the Subscription settings."
             )
           ]}
        ]
      },
      %{
        title: gettext("§14. Plan changes, cancellation and non-payment"),
        blocks: [
          {:ol,
           [
             gettext(
               "Switching to a higher Plan takes effect immediately. The payment operator immediately charges the price difference for the remaining part of the current Billing Period, and the Service Provider issues an invoice for it in accordance with §13(6)."
             ),
             gettext(
               "Switching to a lower Plan and cancelling a paid Plan take effect from the end of the paid Billing Period. Until that day the Customer uses the existing Plan."
             ),
             gettext(
               "The fee for a Billing Period that has begun is non-refundable, also with annual payment, unless the Terms of Service or a mandatory provision of law provide otherwise."
             ),
             gettext(
               "After cancellation, the Organization moves to the Free Plan. If it exceeds that Plan's limits, §12(6) and (7) apply."
             ),
             gettext(
               "When a payment fails, the payment operator retries it up to 8 times within 14 days. During that time the paid Plan continues to work unchanged."
             ),
             gettext(
               "If no attempt succeeds, the payment operator cancels the Subscription and the Organization moves to the Free Plan. If the Organization exceeds the Free Plan's limits, §12(6) and (7) apply. Customer Data is not deleted for this reason."
             )
           ]}
        ]
      },
      %{
        title: gettext("§15. Customer obligations and prohibited activities"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Customer uses the Service in accordance with the law, the Terms of Service and the Service's intended purpose."
             ),
             gettext(
               "The Customer is responsible for the correctness of Customer Data, the content of documents and their compliance with the law, including tax law."
             ),
             gettext(
               "The Customer warrants that it has the right to enter third parties' data into the Service, including data of counterparties and employees."
             ),
             {:list, gettext("The following are prohibited:"),
              [
                gettext("providing unlawful content,"),
                gettext("issuing documents that do not correspond to actual events,"),
                gettext("sending unsolicited or misleading messages through the Service,"),
                gettext("attempting to gain access to the data of other Organizations,"),
                gettext("circumventing security measures, limits and Plan restrictions,"),
                gettext("disrupting the operation of the Service or overloading it with excessive requests,"),
                gettext("introducing malicious software,"),
                gettext("reselling access to the Service without the Service Provider's consent.")
              ]},
             gettext(
               "Security testing of the version operated by the Service Provider requires its prior consent. Vulnerabilities found should be reported to kontakt@firmowid.pl."
             ),
             gettext(
               "The Service sends e-mails to counterparties, including invoices and payment reminders, on behalf of the Customer. The Customer is responsible for having the right to send them to the addresses provided."
             )
           ]}
        ]
      },
      %{
        title: gettext("§16. Illegal content and notices"),
        blocks: [
          {:ol,
           [
             gettext(
               "The point of contact for authorities and users under Regulation (EU) 2022/2065 on digital services is kontakt@firmowid.pl. You may write in Polish and in English."
             ),
             gettext(
               "Anyone may report content they consider illegal. The notice should contain: an indication of the content and where it is located, a justification, the notifier's details and a statement that the notice is submitted in good faith."
             ),
             gettext(
               "The Service Provider confirms receipt of the notice and handles it without undue delay, no later than within 14 days."
             ),
             gettext(
               "When a notice is justified, the Service Provider may remove the content, restrict access to it, suspend the Account or terminate the Agreement. It informs the notifier and the Customer to whom the content relates of the decision and the reasons for it."
             ),
             gettext(
               "The decision may be appealed within 14 days by writing to the address in paragraph 1. The Service Provider handles the appeal within 14 days."
             ),
             gettext("The Service Provider has no obligation to monitor Customer Data on an ongoing basis.")
           ]}
        ]
      },
      %{
        title: gettext("§17. Availability and changes to the Service"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service Provider makes efforts to ensure that the Service works continuously and correctly. It does not guarantee operation without interruptions and errors."
             ),
             gettext(
               "The Service Provider may carry out technical work that causes interruptions. It gives advance notice of planned longer interruptions when possible."
             ),
             gettext(
               "The Service Provider may change the Service: add features and change how they work and look. A change that does not restrict the Customer's rights is not an amendment to the Terms of Service."
             ),
             gettext(
               "The Service Provider gives at least 30 days' notice of the withdrawal of a significant feature of a paid Plan. The Customer may then cancel the Plan with a refund of the fee for the unused part of the Billing Period."
             ),
             gettext(
               "The Service Provider may temporarily restrict access to the Service when data security requires it, for the time necessary to remove the threat."
             ),
             gettext(
               "Features marked as experimental or made available in early access may work unstably, change and be withdrawn without the notice period in paragraph 4. They are not part of the scope of the Plan."
             )
           ]}
        ]
      },
      %{
        title: gettext("§18. Liability"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service Provider is liable to the Customer for damage caused by culpable non-performance or improper performance of the Agreement, within the limits of actual loss. It is not liable for lost profits."
             ),
             gettext(
               "The Service Provider's total liability to the Customer is limited to the sum of fees paid by the Customer for the 12 months before the event that caused the damage. On the Free Plan, the Service Provider is not liable for damage resulting from the use of the Service, subject to paragraph 4."
             ),
             {:list, gettext("The Service Provider is not liable for:"),
              [
                gettext("the content and correctness of Customer Data and of documents issued by the Customer,"),
                gettext("the tax, accounting and HR consequences of the Customer's decisions,"),
                gettext(
                  "the operation and unavailability of KSeF, banks, the Open Banking provider, the payment operator, Integration providers, AI Apps and public registers,"
                ),
                gettext("the consequences of using the results of AI Features without checking them,"),
                gettext("actions performed by AI Apps, API keys and persons to whom the Customer has given access,"),
                gettext("the consequences of the Customer disclosing a password or API key,"),
                gettext(
                  "the consequences of force majeure, that is external events that could not be foreseen or prevented."
                )
              ]},
             gettext(
               "The limitations in paragraphs 1, 2 and 3 do not apply to damage caused intentionally, personal injury or cases in which mandatory provisions of law do not allow liability to be limited. They do not limit liability arising from personal data protection law."
             ),
             gettext("Liability under the statutory warranty (rękojmia) is excluded."),
             gettext(
               "The Customer indemnifies the Service Provider against third-party claims arising from unlawful Customer Data or from use of the Service in breach of the Terms of Service."
             )
           ]}
        ]
      },
      %{
        title: gettext("§19. Complaints"),
        blocks: [
          {:ol,
           [
             gettext(
               "A complaint may be submitted by e-mail to kontakt@firmowid.pl or through the help form in the application."
             ),
             gettext(
               "A complaint should contain: the Account's e-mail address, the name of the Organization, a description of the problem and what the Customer expects."
             ),
             gettext(
               "The Service Provider responds to a complaint within 14 days of receiving it. If it needs additional information, the time limit runs from receipt of that information."
             ),
             gettext(
               "The reply is sent to the e-mail address from which the complaint was sent or to the Account's address."
             )
           ]}
        ]
      },
      %{
        title: gettext("§20. Personal data"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service Provider is the controller of Users' data needed to maintain Accounts, for billing and for contact. The rules are described in the Privacy Policy."
             ),
             gettext(
               "For personal data contained in Customer Data, including data of counterparties and employees, the controller is the Customer, and the Service Provider processes it on the Customer's behalf."
             ),
             gettext(
               "By accepting the Terms of Service, the Customer concludes with the Service Provider an agreement for entrusting the processing of personal data with the content of the Data Processing Terms. The Data Processing Terms are part of the Terms of Service."
             ),
             gettext(
               "Data sent to KSeF is processed by the Head of the National Revenue Administration (Szef Krajowej Administracji Skarbowej) as a separate controller."
             ),
             gettext(
               "The Privacy Policy provides information on the processing of personal data. It is not part of the Agreement."
             )
           ]}
        ]
      },
      %{
        title: gettext("§21. Customer Data, export and switching providers"),
        blocks: [
          {:ol,
           [
             gettext(
               "Customer Data belongs to the Customer. The Service Provider uses it only to provide the Service, to ensure its security and to fulfill legal obligations."
             ),
             gettext(
               "The Service Provider may create aggregated, anonymous statistics on the use of the Service. Such statistics do not make it possible to identify the Customer, its counterparties or employees."
             ),
             gettext(
               "The Customer may at any time download its documents in the formats available in the Service, in particular invoices in PDF, a ZIP package with the month's documents and data through the API."
             ),
             gettext(
               "The Customer may at any time notify its intention to switch to another provider or to its own infrastructure by writing to kontakt@firmowid.pl. A 30-day transition period runs from the notification. During that time the Service works unchanged, and the Service Provider helps transfer the data."
             ),
             gettext(
               "At the Customer's request, the Service Provider hands over all Customer Data: documents and files, invoices with data from KSeF, counterparties, transactions and matches, projects, time records and team data. It hands them over in a commonly used machine-readable format (CSV or JSON) together with the document files. The handover does not include passwords, API keys, KSeF and bank login credentials or internal technical data of the Service."
             ),
             gettext(
               "After the transition period, the Customer has at least 30 days to download the data. After that the Agreement expires, and the data is deleted in accordance with §23."
             ),
             gettext(
               "Handing over data and help with switching providers are free of charge, in accordance with Regulation (EU) 2023/2854."
             ),
             {:list, gettext("Members of the Service Provider's team may enter an Organization as its Owner only:"),
              [
                gettext(
                  "at the request or with the consent of the Customer, for example when a support request is made,"
                ),
                gettext("when it is necessary to fix a failure or a security threat,"),
                gettext("when the law requires it.")
              ],
              gettext(
                "Access is limited to authorized persons bound by confidentiality. They do not change Customer Data without the Customer's instruction, except for actions necessary to fix a failure."
              )},
             {:list, gettext("The following rules apply to the access under paragraph 8:"),
              [
                gettext(
                  "only members of the Service Provider's team who have been granted this permission may enter an Organization; they enter as the Owner and see and can do the same as the Owner, with the exceptions below; a bar on the screen shows that someone has entered,"
                ),
                gettext(
                  "every entry is recorded: who entered, into whose Account, into which Organization, when it started and when it ended; the entries cannot be changed or deleted; they exist as long as the Organization,"
                ),
                gettext("an entry ends automatically after one hour at the latest,"),
                gettext(
                  "during an entry it is not possible to close the Account, create an API key, create or accept an invitation to the Organization, connect an AI App or decide on an amendment to the Terms of Service,"
                ),
                gettext(
                  "during an entry it is possible to create a public link to an invoice, which the Customer may later revoke in accordance with §6(6),"
                ),
                gettext(
                  "during an entry the Service does not collect analytics data; technical error reports are sent as usual,"
                ),
                gettext(
                  "the Owner does not receive a notification of the entry; the Service Provider makes the list of entries into the Organization available to the Customer on request sent to kontakt@firmowid.pl."
                )
              ]},
             gettext(
               "The Service Provider makes backups of the database and files for the purpose of restoring the Service after a failure and keeps them for up to 30 days. Backups do not replace the Customer's own archive. The Customer should keep the documents required of it by law also outside the Service."
             ),
             gettext(
               "The Service's servers, database and files are located in Poland (Warsaw). The transfer of data to providers is described in the Data Processing Terms and the Privacy Policy."
             )
           ]}
        ]
      },
      %{
        title: gettext("§22. Intellectual property"),
        blocks: [
          {:ol,
           [
             gettext(
               "The rights to the name, logo, appearance and content of the firmowid.pl website belong to the Service Provider."
             ),
             gettext(
               "For the term of the Agreement, the Service Provider grants the Customer a non-exclusive and non-transferable right to use the Service within the scope of the Plan."
             ),
             gettext(
               "Firmowid's source code is available under the AGPL-3.0 license. The Terms of Service do not limit the rights arising from that license and do not grant rights to the Service Provider's trademarks."
             ),
             gettext(
               "The Customer may submit comments and ideas. The Service Provider may use them without remuneration."
             ),
             gettext(
               "The Service Provider may show the Customer's name and logo on its customer list only with the Customer's consent."
             )
           ]}
        ]
      },
      %{
        title: gettext("§23. Account deletion and termination of the Agreement"),
        blocks: [
          {:ol,
           [
             gettext("A User may delete their Account in the settings at any time. Deletion is irreversible."),
             gettext(
               "When the Owner deletes their Account, the Organizations they own are also deleted in full, together with all their data, including data entered by other Users. The other Users lose access to these Organizations. To avoid this, the Owner may first transfer ownership in accordance with §5(7). Before deletion, the Customer should download the data it needs."
             ),
             gettext(
               "When an Account is deleted by a User who is an employee in another Customer's Organization, their Account disappears, but their employee data remains in that Organization: name, contact details, account number, addresses, working time, leave, business trips, contracts and salaries. That Customer is the controller of this data."
             ),
             gettext(
               "Data disappears from the Service immediately after deletion. Backups of the database and files still exist for up to 30 days."
             ),
             gettext(
               "Deletion does not cover data that the Service Provider must retain under the law, in particular Subscription billing documents, or data that the Customer has passed to KSeF, a bank, Integration providers or AI Apps."
             ),
             gettext(
               "Deletion of the Account by the Owner ends the Subscription. The fee for a Billing Period that has already begun is non-refundable."
             ),
             gettext(
               "The Service Provider may terminate the Agreement with 30 days' notice for important reasons, in particular when it stops providing the Service. In that case it refunds the fee for the unused part of the Billing Period."
             ),
             {:list,
              gettext(
                "The Service Provider may suspend the Account or terminate the Agreement with immediate effect when the Customer or a User:"
              ),
              [
                gettext("grossly violates the Terms of Service or the law,"),
                gettext("provides unlawful content,"),
                gettext("acts to the detriment of the Service or other Customers,"),
                gettext("has provided false data that is relevant to the Agreement.")
              ]},
             gettext(
               "Before suspension or termination of the Agreement, the Service Provider calls for the violations to stop, unless the violation requires an immediate response. The Customer may appeal the decision within 14 days."
             ),
             gettext(
               "After the Service Provider terminates the Agreement, the Customer has 30 days to download the data, unless the reason was the provision of unlawful content or a security threat."
             )
           ]}
        ]
      },
      %{
        title: gettext("§24. Changes to the Terms of Service and the Price List"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service Provider may amend the Terms of Service for important reasons. These are: a change in the law or its interpretation, a decision of an authority, new or changed features, a change of providers, security considerations, preventing abuse, a change in the Service Provider's details and the need to clarify the wording."
             ),
             gettext(
               "The Service Provider gives notice of an amendment to the Terms of Service by e-mail or by a message in the Service at least 14 days before it takes effect. A shorter period is possible when the law or security requires it."
             ),
             gettext(
               "The Owner accepts the amendment in the Service on behalf of the Customer. Until the amendment takes effect, the Owner may accept or refuse it and change that decision. Once accepted, the amendment applies to the Organization at once, also before the day it takes effect; a refusal before that day brings back the previous terms until then. A Customer who does not agree to the amendment may terminate the Agreement before it takes effect and then receives a refund of the fee for the unused part of the Billing Period. If the amendment has not been accepted by the day it takes effect, access to the Organization is suspended until the Owner accepts it or deletes the Account."
             ),
             gettext(
               "The Service Provider gives at least 30 days' notice of a price change and of a reduction in the scope of a Plan. The change does not apply to a Billing Period already paid for and takes effect from the next renewal."
             ),
             gettext(
               "Changes to the list of Integrations and the list of sub-processors, and the addition of new features, take place on the terms described in §11, in the Data Processing Terms and in §17."
             )
           ]}
        ]
      },
      %{
        title: gettext("§25. Final provisions"),
        blocks: [
          {:ol,
           [
             gettext("The Agreement is governed by Polish law."),
             gettext("Disputes are resolved by the court competent for the Service Provider's registered office."),
             {:list,
              gettext(
                "If the Customer is a natural person who concludes the Agreement directly related to their business activity, but the Agreement is not of a professional nature for them, then, to the extent that the law grants them protection as a consumer:"
              ),
              [
                gettext(
                  "paragraph 2 does not apply to them, nor do those provisions of the Terms of Service, including §18, that would be prohibited in relation to them,"
                ),
                gettext(
                  "they may withdraw from the Agreement within 14 days of its conclusion without giving a reason, by sending a statement to kontakt@firmowid.pl,"
                ),
                gettext(
                  "to meet the deadline it is enough to send the statement before the period expires; the statement may also be sent by post to the Service Provider's address given in §1,"
                ),
                gettext(
                  "they may use this model statement, although it is not mandatory: “Alergeek Ventures sp. z o.o., ul. Władysława Syrokomli 24/10, 30-102 Kraków, kontakt@firmowid.pl. I hereby withdraw from the agreement for the provision of the Firmowid service concluded on [date]. Full name, company name and NIP, e-mail address of the Account, date.”,"
                ),
                gettext(
                  "after withdrawal the Service Provider refunds the payments received within 14 days, using the same payment method and without any fees, subject to the next point,"
                ),
                gettext(
                  "if, at their express request, a paid Plan started before that period expired, on withdrawal they pay for the time the Plan was used up to the day of withdrawal."
                )
              ]},
             gettext(
               "If any provision of the Terms of Service proves invalid, the remaining provisions remain in force."
             ),
             gettext(
               "The Service Provider may transfer the rights and obligations under the Agreement to another entity as part of a transfer of the business or of the Service. It informs the Customer of this at least 30 days in advance, and the Customer may then terminate the Agreement. The Customer may transfer the Agreement to another entity with the Service Provider's consent."
             ),
             gettext(
               "The Terms of Service are drawn up in Polish. Versions in other languages are translations. In case of discrepancies, the Polish version is binding."
             ),
             gettext(
               "The Service Provider makes previous versions of the Terms of Service available on request sent to kontakt@firmowid.pl."
             ),
             gettext("Annex: Terms for entrusting the processing of personal data.")
           ]}
        ]
      }
    ]
  end
end
