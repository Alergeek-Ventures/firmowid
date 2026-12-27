defmodule Firmowid.Core.CompanyBrief do
  @moduledoc """
  What a company's inbox waits for, what arrived lately and how fresh the bank and KSeF data are, for
  whoever asks an AI client or the assistant what is new and what needs them.
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Core.Actions.GetCompanyBrief

  actions do
    action :get, :map do
      description "Return what waits in the company's inbox, what is new since a day and how fresh the data is."
      allow_nil? false

      argument :since, :date,
        description: "The first day whose new records count, e.g. the day the user last asked. Yesterday by default."

      constraints fields: [
                    waiting_count: [
                      type: :integer,
                      allow_nil?: false,
                      description: "How many matters wait in the inbox."
                    ],
                    waiting: [
                      type: {:array, :map},
                      allow_nil?: false,
                      description: "The inbox's sections with something in them, the most pressing first.",
                      constraints: [
                        items: [
                          fields: [
                            section: [type: :string, allow_nil?: false],
                            count: [type: :integer, allow_nil?: false],
                            first: [
                              type: {:array, :map},
                              allow_nil?: false,
                              description:
                                "Its first rows, the most urgent on top. Shorter than count when there are more.",
                              constraints: [
                                items: [
                                  fields: [
                                    title: [type: :string, allow_nil?: false],
                                    category: [type: :string, allow_nil?: false],
                                    who: [
                                      type: :string,
                                      description: "The counterparty or the person it concerns."
                                    ],
                                    amount: [type: :string],
                                    due_on: [type: :date],
                                    paid_on: [type: :date],
                                    starts_on: [
                                      type: :date,
                                      description: "First day of a requested leave."
                                    ],
                                    ends_on: [type: :date]
                                  ]
                                ]
                              ]
                            ]
                          ]
                        ]
                      ]
                    ],
                    since: [type: :date, allow_nil?: false],
                    new_cost_invoices: [
                      type: :map,
                      allow_nil?: false,
                      constraints: [
                        fields: [
                          count: [type: :integer, allow_nil?: false],
                          latest: [
                            type: {:array, :map},
                            allow_nil?: false,
                            constraints: [
                              items: [
                                fields: [
                                  seller: [type: :string],
                                  number: [type: :string],
                                  amount: [
                                    type: :string,
                                    allow_nil?: false,
                                    description:
                                      "Negative for a cost, positive for a refund the seller owes, such as a correction."
                                  ],
                                  due_on: [type: :date]
                                ]
                              ]
                            ]
                          ]
                        ]
                      ]
                    ],
                    new_transactions: [
                      type: :map,
                      allow_nil?: false,
                      constraints: [
                        fields: [
                          count: [type: :integer, allow_nil?: false],
                          matched: [
                            type: :integer,
                            allow_nil?: false,
                            description: "How many of them already have their invoice, salary or other purpose."
                          ],
                          latest: [
                            type: {:array, :map},
                            allow_nil?: false,
                            constraints: [
                              items: [
                                fields: [
                                  counterparty: [type: :string],
                                  amount: [
                                    type: :string,
                                    allow_nil?: false,
                                    description: "Negative when the company paid."
                                  ],
                                  booked_on: [type: :date, allow_nil?: false]
                                ]
                              ]
                            ]
                          ]
                        ]
                      ]
                    ],
                    bank_accounts: [
                      type: {:array, :map},
                      allow_nil?: false,
                      description: "The accounts connected with a bank; empty when no bank is connected.",
                      constraints: [
                        items: [
                          fields: [
                            name: [type: :string],
                            currency: [type: :string, allow_nil?: false],
                            last_fetched_at: [
                              type: :string,
                              description:
                                "Polish time. Later transfers are not in Firmowid yet; null before the first fetch."
                            ],
                            stopped: [
                              type: :boolean,
                              allow_nil?: false,
                              description:
                                "The last synchronization failed, the bank's consent ended or the plan's limit of accounts paused the account; new transfers may be missing."
                            ]
                          ]
                        ]
                      ]
                    ],
                    ksef: [
                      type: :map,
                      allow_nil?: false,
                      constraints: [
                        fields: [
                          status: [
                            type: :atom,
                            allow_nil?: false,
                            constraints: [
                              one_of: [:disconnected, :connecting, :connected, :expired]
                            ]
                          ],
                          last_fetched_at: [
                            type: :string,
                            description:
                              "When cost invoices were last fetched, in Polish time; null when not in the last 30 days."
                          ]
                        ]
                      ]
                    ]
                  ]

      run GetCompanyBrief
    end
  end

  policies do
    # Those who see the company's inbox; each of them gets their own part of it.
    policy action(:get) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end
end
