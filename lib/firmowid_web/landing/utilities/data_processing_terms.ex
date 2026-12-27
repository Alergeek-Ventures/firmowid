defmodule FirmowidWeb.Landing.Utilities.DataProcessingTerms do
  @moduledoc """
  The Data Processing Terms (`/zasady-powierzenia`), an annex to the Terms of Service:
  how Firmowid processes, as a processor, the personal data customers enter, and the
  list of sub-processors in §9.

  The text lives only here, as data rendered by
  `FirmowidWeb.Landing.Components.LegalDocument`. The sub-processor list must say what
  the code does and match the integrations page
  (`FirmowidWeb.Landing.Utilities.Integrations`): change both in the same pull request.

  The page is published together with the new Terms of Service and Privacy Policy, on
  the same switch as the integrations page (`Integrations.published?/0`). Its date is
  the version of the legal texts (`Firmowid.Core.Terms.version/0`).
  """

  use Gettext, backend: Firmowid.Gettext

  alias FirmowidWeb.Landing.Components.LegalDocument

  @doc "The page title, also used as its heading."
  @spec title() :: String.t()
  def title, do: gettext("Data Processing Terms")

  @doc "The page meta description."
  @spec description() :: String.t()
  def description,
    do:
      gettext(
        "Firmowid's Data Processing Terms set out how we process personal data that customers enter into the service, and list our sub-processors."
      )

  @doc "The paragraph under the heading."
  @spec intro() :: String.t()
  def intro,
    do:
      gettext(
        "Terms for entrusting the processing of personal data, an annex to the Terms of Service. Capitalized terms have the meaning given in the Terms of Service."
      )

  @doc "The sections, with the sub-processor list dated `as_of` (already formatted)."
  @spec sections(String.t()) :: [LegalDocument.section()]
  def sections(as_of) do
    [
      %{
        title: gettext("§1. Parties and subject"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Customer is the controller of the personal data contained in the Customer Data, or processes it on behalf of another controller and is entitled to entrust it further."
             ),
             gettext(
               "The Service Provider is the processor. It processes this data on behalf of the Customer under Article 28 GDPR."
             ),
             gettext(
               "The Data Processing Terms do not cover data of which the Service Provider is the controller. The Privacy Policy describes that data."
             )
           ]}
        ]
      },
      %{
        title: gettext("§2. Scope, purpose and duration"),
        blocks: [
          {:ol,
           [
             {:lead, gettext("Categories of persons:"),
              gettext(
                "the Customer's counterparties and their representatives, the Customer's employees and collaborators, buyers and payers shown in documents, transfers and data from Integrations, other persons named in documents."
              )},
             {:list, {:lead, gettext("Categories of data:")},
              [
                gettext("identification and contact data: name, company name, NIP, address, e-mail, phone,"),
                gettext("data from invoices and documents: line items, amounts, dates, account numbers,"),
                gettext("data from bank accounts: accounts, transactions, payment references and parties to transfers,"),
                gettext(
                  "work data: working time, projects, rates, salaries, leave and absences, business trips, contracts and employee documents,"
                ),
                gettext("other data that the Customer enters into the Service.")
              ]},
             gettext(
               "The Service is not designed for the deliberate processing of special categories of data (Article 9 GDPR). Employee documents that the Customer uploads, for example sick notes, may nevertheless contain health data. The Customer decides whether to upload them, is responsible for the legal basis and limits the scope to what is necessary. The Service Provider processes such data in the same way as other Customer Data: when an uploaded file goes through data reading, the whole file goes to the AI Features provider from the list in §9."
             ),
             {:lead, gettext("Purpose:"),
              gettext(
                "providing the Service under the Terms of Service, including the operation of the features and Integrations enabled by the Customer."
              )},
             {:lead, gettext("Nature:"),
              gettext(
                "processing in IT systems: recording, storage, organization, reading from documents, compiling, transmission and erasure."
              )},
             {:lead, gettext("Duration:"),
              gettext("for the term of the Agreement and until the data is deleted after it ends.")}
           ]}
        ]
      },
      %{
        title: gettext("§3. The Customer's instructions"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Service Provider processes data only on the Customer's documented instructions. The instructions are: the Terms of Service, the Data Processing Terms, the Organization's settings and the actions performed in the Service by the Customer's Users, AI Apps and API keys."
             ),
             gettext(
               "Enabling a feature, an Integration, or a connection to KSeF or a bank is an instruction to process data to the extent needed for it to work."
             ),
             gettext(
               "The Service Provider informs the Customer if it considers that an instruction infringes data protection law."
             ),
             gettext(
               "If the law requires the Service Provider to process data otherwise, it informs the Customer before starting, unless the law prohibits this."
             )
           ]}
        ]
      },
      %{
        title: gettext("§4. The Service Provider's obligations"),
        blocks: [
          {:ol,
           [
             gettext("It gives access to data only to authorized persons bound by confidentiality."),
             gettext(
               "It applies technical and organizational measures appropriate to the risk (Article 32 GDPR), in particular: encrypted connections, role-based access control, separation of Organization data, storing passwords and keys as hashes, backups and error monitoring."
             ),
             gettext(
               "It helps the Customer respond to requests from data subjects. A request that reaches the Service Provider is passed on to the Customer and not answered by the Service Provider itself."
             ),
             gettext(
               "It helps the Customer meet the obligations under Articles 32 to 36 GDPR, to the extent of the information it holds."
             ),
             gettext(
               "It notifies the Customer of a breach of the entrusted data without undue delay and no later than 48 hours after discovering it, at the Owner's e-mail address. The notification contains the information under Article 33(3) GDPR known at that time."
             ),
             gettext(
               "It makes available to the Customer the information needed to demonstrate compliance with Article 28 GDPR."
             )
           ]}
        ]
      },
      %{
        title: gettext("§5. Sub-processors"),
        blocks: [
          {:ol,
           [
             gettext("The Customer agrees that the Service Provider may use the sub-processors listed in §9."),
             gettext(
               "The Service Provider concludes an agreement with each of them that imposes data protection obligations no less strict than the Data Processing Terms. It is liable to the Customer for their actions as for its own."
             ),
             gettext(
               "The Service Provider gives at least 14 days' notice by e-mail or by a message in the Service before adding or changing a sub-processor. If the Customer accepts the change in the Service earlier, the new sub-processor may process its data from that acceptance."
             ),
             gettext(
               "During that time the Customer may object on reasonable grounds. If the parties do not find a solution, the Customer may terminate the Agreement with a refund of the fee for the unused part of the Billing Period."
             ),
             gettext(
               "A provider used only by a feature or Integration that the Customer enables processes data only from the moment it is enabled."
             ),
             gettext(
               "The following are not sub-processors, because the Customer itself passes data to them or they act as separate controllers: KSeF, the bank, the Open Banking provider (GoCardless SAS), public registers, NBP and Open Exchange Rates, providers of AI Apps, programs to which the Customer has given an API key, Integration providers and invoice recipients."
             )
           ]}
        ]
      },
      %{
        title: gettext("§6. Transfers outside the EEA"),
        blocks: [
          {:ol,
           [
             gettext("The Service's servers, database and files are in Poland (Warsaw)."),
             gettext(
               "A transfer to a sub-processor outside the European Economic Area takes place in accordance with Chapter V GDPR: on the basis of a European Commission adequacy decision or standard contractual clauses."
             ),
             gettext("The list in §9 states the transfer basis for each provider.")
           ]}
        ]
      },
      %{
        title: gettext("§7. Audits"),
        blocks: [
          {:ol,
           [
             gettext(
               "The Customer may check whether the Service Provider complies with the Data Processing Terms. In the first place, the Service Provider answers the Customer's questions in writing and makes documents available."
             ),
             gettext(
               "If that is not enough, the Customer may carry out an audit no more than once a year, announced 30 days in advance, remotely, on working days, lasting up to one day."
             ),
             gettext(
               "The auditor may not be a competitor of the Service Provider. The auditor signs a confidentiality undertaking and gets no access to other customers' data."
             ),
             gettext("Each party bears its own costs of the audit."),
             gettext(
               "The limits in paragraph 2 do not apply to an audit after a data breach or an audit required by a supervisory authority."
             )
           ]}
        ]
      },
      %{
        title: gettext("§8. Termination and liability"),
        blocks: [
          {:ol,
           [
             gettext(
               "After the Agreement ends, the Service Provider deletes the entrusted data within the time limits set in the Terms of Service, unless the law requires it to be kept longer. Before deletion the Customer may download the data under §21 of the Terms of Service."
             ),
             gettext(
               "The Customer is responsible for having a legal basis for processing the data it enters and for having informed the data subjects."
             ),
             gettext(
               "The parties' liability to each other is set out in the Terms of Service. This does not limit the rights of data subjects or liability to them under Article 82 GDPR."
             ),
             gettext(
               "In case of conflict between the Data Processing Terms and the Terms of Service on data protection matters, the Data Processing Terms prevail."
             )
           ]}
        ]
      },
      %{
        title: gettext("§9. List of sub-processors"),
        blocks: [
          {:p,
           gettext("As of %{date}. The current list: firmowid.pl/zasady-powierzenia.",
             date: as_of
           )},
          {:table,
           [
             gettext("Entity and address"),
             gettext("Purpose"),
             gettext("Data"),
             gettext("Where the data is"),
             gettext("Basis when data goes to a US company")
           ], subprocessors()},
          {:p,
           gettext(
             "Providers to which the Service Provider passes data as a controller. They do not process Customer Data on the Customer's behalf and are not sub-processors; they are listed here for transparency. Google, Meta (Facebook) and Apple act as separate controllers when a User signs in with an account from one of these providers."
           )},
          {:table,
           [
             gettext("Entity and address"),
             gettext("Purpose"),
             gettext("Data"),
             gettext("Where the data is"),
             gettext("Basis when data goes to a US company")
           ], controller_providers()},
          {:p, gettext("Notes on the last column:")},
          {:ul,
           [
             gettext(
               "The “DPF program” (Data Privacy Framework) is an EU-recognized way of transferring data to US companies that have joined it."
             ),
             gettext(
               "“Standard contractual clauses” are a model contract approved by the European Commission for transfers of data outside the EU."
             ),
             gettext(
               "Sentry and PostHog keep our data in the EU, but they are US companies, which is why they also have an entry in this column."
             )
           ]}
        ]
      }
    ]
  end

  defp subprocessors do
    na = gettext("not applicable")
    scc = gettext("standard contractual clauses")
    dpf = gettext("DPF program")
    eu = gettext("European Union")
    usa = gettext("USA")

    [
      [
        "OVH Sp. z o.o., ul. Powstańców Śląskich 9, 53-332 Wrocław",
        gettext("servers, database, files"),
        gettext("all data in the application"),
        gettext("Poland (Warsaw)"),
        na
      ],
      [
        "OpenAI Ireland Ltd, The Liffey Trust Centre, 117–126 Sheriff Street Upper, Dublin 1",
        gettext("AI features of the Service"),
        gettext("as in the Privacy Policy, §5"),
        usa,
        scc
      ],
      [
        "Anthropic Ireland, Limited, 6th Floor, South Bank House, Barrow Street, Dublin 4",
        gettext("AI features of the Service"),
        gettext("as in the Privacy Policy, §5"),
        usa,
        scc
      ],
      [
        "OpenRouter, Inc., 169 Madison Ave #2404, New York",
        gettext("passing requests to AI models"),
        gettext("as in the Privacy Policy, §5"),
        usa,
        scc
      ],
      [
        "Resend (Plus Five Five, Inc.), 2261 Market Street #5039, San Francisco",
        gettext("sending e-mails"),
        gettext("recipient's address, content, attachments"),
        usa,
        scc
      ],
      [
        "Sentry (Functional Software, Inc.), 45 Fremont Street, San Francisco",
        gettext("error reports and logs"),
        gettext("technical data, internal user and company ID, country and city"),
        eu,
        dpf
      ],
      [
        "PostHog Inc., 2261 Market Street #4008, San Francisco",
        gettext("analytics, session recordings, help form"),
        gettext("events, account e-mail, company, role, approximate location"),
        eu,
        dpf
      ],
      [
        "Cloudflare, Inc., 101 Townsend Street, San Francisco",
        gettext("proxy in front of the application"),
        gettext("all traffic to the application, IP address"),
        gettext("servers worldwide"),
        gettext("DPF program; standard contractual clauses for other countries outside the EEA")
      ]
    ]
  end

  defp controller_providers do
    scc = gettext("standard contractual clauses")
    dpf = gettext("DPF program")
    eu_us = gettext("European Union and USA")

    [
      [
        "Stripe Payments Europe, Limited, One Wilton Park, Wilton Place, Dublin 2",
        gettext("plan payments"),
        gettext("company name, address, NIP, owner's e-mail"),
        eu_us,
        dpf
      ],
      [
        "Google Ireland Limited, Gordon House, Barrow Street, Dublin 4",
        gettext("Google sign-in, counterparty website icons"),
        gettext("e-mail, name, photo; counterparty website address"),
        eu_us,
        dpf
      ],
      [
        "Meta Platforms Ireland Limited, Merrion Road, Dublin 4",
        gettext("Facebook sign-in"),
        gettext("e-mail address, account identifier"),
        eu_us,
        dpf
      ],
      [
        "Apple Distribution International Limited, Hollyhill Industrial Estate, Hollyhill, Cork",
        gettext("Apple sign-in, forwarding messages sent to the User's relay address"),
        gettext("e-mail address, account identifier, content of the forwarded messages"),
        eu_us,
        scc
      ]
    ]
  end
end
