defmodule FirmowidWeb.Billing.Utilities.PlanOffer do
  @moduledoc """
  What each offered plan includes, as the pricing page and the subscription settings compare the
  plans: who a plan is for, the rows that set the plans apart and every feature by section.

  A row is its label and one value per plan, in the order of `plans/0`. A value is the text shown
  for the plan, or whether the plan includes the feature. The limits and the features that only
  some plans include come from `Firmowid.Billing.PlanCatalog`, which the app enforces.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog

  @type value :: String.t() | boolean()
  @type row :: {String.t(), [value()]}

  @plans [:free, :mini, :przedsiebiorca, :firma]

  @audiences %{
    free: gettext_noop("For everyone who issues invoices in KSeF"),
    mini: gettext_noop("For sole traders who want email notifications and a second bank"),
    przedsiebiorca: gettext_noop("For sole traders with several accounts and small teams"),
    firma: gettext_noop("For service companies with 6–20 people")
  }

  @key_rows [
    {gettext_noop("KSeF: sending invoices and downloading purchases"),
     [
       gettext_noop("unlimited"),
       gettext_noop("unlimited"),
       gettext_noop("unlimited"),
       gettext_noop("unlimited")
     ]},
    {gettext_noop("Banks"), :bank_institutions},
    {gettext_noop("Document OCR"), :monthly_ocr_documents},
    {gettext_noop("AI assistant in the app"), :monthly_assistant_questions},
    {gettext_noop("Users"), :users}
  ]

  # A label that needs a word of explanation on the pricing page, with that word.
  @notes [
    {gettext_noop("Banks"), gettext_noop("One bank includes all your accounts in it.")},
    {gettext_noop("Document OCR"),
     gettext_noop("Firmowid reads the data from a PDF or a photo. Invoices from KSeF do not count towards the limit.")}
  ]

  @sections [
    {gettext_noop("Invoices and KSeF"),
     [
       {gettext_noop("Sales invoices"),
        [
          gettext_noop("unlimited"),
          gettext_noop("unlimited"),
          gettext_noop("unlimited"),
          gettext_noop("unlimited")
        ]},
       {gettext_noop("Clear invoice wizard"), [true, true, true, true]},
       {gettext_noop("Customer database with cooperation statistics"), [true, true, true, true]},
       {gettext_noop("Invoices in 33 currencies"), [true, true, true, true]},
       {gettext_noop("Reverse charge for EU customers (automatic)"), [true, true, true, true]},
       {gettext_noop("ZIP package for your accountant"), [true, true, true, true]},
       {gettext_noop("Separate role for your accountant"), [true, true, true, true]},
       {gettext_noop("Emails about new purchase invoices in KSeF"), :ksef_invoice_emails},
       {gettext_noop("Invoices without the Firmowid logo"), :unbranded_invoices},
       {gettext_noop("Payment reminders to clients"), :payment_reminders}
     ]},
    {gettext_noop("Banking and payments"),
     [
       {gettext_noop("27 banks and fintechs, including Revolut and Wise"), [true, true, true, true]},
       {gettext_noop("Automatic matching of transfers to invoices"), [true, true, true, true]}
     ]},
    {gettext_noop("Analysis"),
     [
       {gettext_noop("Income and cost analysis"), [true, true, true, true]},
       {gettext_noop("Project cost"), [true, true, true, true]}
     ]},
    {gettext_noop("ChatGPT and integrations"),
     [
       {gettext_noop("Integration with AI assistants (Claude, ChatGPT, Cursor, Grok and others)"), :mcp},
       {gettext_noop("The assistant on the most capable AI model"), :advanced_assistant},
       {gettext_noop("Invoices from Stripe payments, sent to KSeF"), [true, true, true, true]},
       {gettext_noop("REST API"), [true, true, true, true]}
     ]},
    {gettext_noop("Data and security"), [{gettext_noop("Self-host, open source (AGPL-3.0)"), [true, true, true, true]}]},
    {gettext_noop("Team and working time"),
     [
       {gettext_noop("Time tracking"),
        [
          gettext_noop("up to 3 projects"),
          gettext_noop("up to 10 projects"),
          gettext_noop("unlimited"),
          gettext_noop("unlimited")
        ]},
       {gettext_noop("PDF time tracking and payroll report"), [true, true, true, true]}
     ]},
    {gettext_noop("HR"),
     [
       {gettext_noop("Leave requests with approval"), :leave_requests},
       {gettext_noop("Employee contracts and documents"), :employee_contracts},
       {gettext_noop("Business trips"), :delegations}
     ]}
  ]

  @doc "Returns the offered plans, cheapest first: the order of every row's values."
  @spec plans() :: [PlanCatalog.offered_plan()]
  def plans, do: @plans

  @doc "Returns who a plan is for."
  @spec audience(PlanCatalog.offered_plan()) :: String.t()
  def audience(plan), do: Gettext.gettext(Firmowid.Gettext, Map.fetch!(@audiences, plan))

  @doc "Returns the rows that set the plans apart at a glance."
  @spec key_rows() :: [row()]
  def key_rows, do: localize(@key_rows)

  @doc "Returns the explanations that go under some row labels, keyed by the label."
  @spec notes() :: %{required(String.t()) => String.t()}
  def notes do
    Map.new(@notes, fn {label, note} ->
      {Gettext.gettext(Firmowid.Gettext, label), Gettext.gettext(Firmowid.Gettext, note)}
    end)
  end

  @doc "Returns every feature of the plans, by titled section."
  @spec sections() :: [{String.t(), [row()]}]
  def sections do
    Enum.map(@sections, fn {title, rows} ->
      {Gettext.gettext(Firmowid.Gettext, title), localize(rows)}
    end)
  end

  @doc """
  Returns the rows that count something a higher plan gives more of, such as users.
  """
  @spec quotas() :: [row()]
  def quotas, do: Enum.filter(rows(), &quota?/1)

  @doc """
  Returns the features a plan adds to the cheaper one; for the cheapest plan, what every plan
  includes. A value is `true`, or the text that goes with the feature.
  """
  @spec added(PlanCatalog.offered_plan()) :: [{String.t(), value()}]
  def added(plan) do
    index = Enum.find_index(@plans, &(&1 == plan))

    for {label, values} = row <- rows(),
        not quota?(row),
        {value, cheaper} = {Enum.at(values, index), index > 0 and Enum.at(values, index - 1)},
        value != false and cheaper == false,
        do: {label, value}
  end

  defp rows, do: key_rows() ++ Enum.flat_map(sections(), fn {_title, rows} -> rows end)

  # A quota is told in words for every plan, and not the same words.
  defp quota?({_label, values}), do: Enum.all?(values, &is_binary/1) and length(Enum.uniq(values)) > 1

  defp localize(rows) do
    Enum.map(rows, fn {label, values} ->
      {Gettext.gettext(Firmowid.Gettext, label), values(values)}
    end)
  end

  # A limit or a feature reads its per-plan value from the billing catalog.
  defp values(key) when is_atom(key), do: Enum.map(@plans, &catalog_value(PlanCatalog.plan!(&1), key))

  defp values(values) do
    Enum.map(values, fn
      value when is_boolean(value) -> value
      value -> Gettext.gettext(Firmowid.Gettext, value)
    end)
  end

  defp catalog_value(%{monthly_ocr_documents: :unlimited}, :monthly_ocr_documents), do: gettext("unlimited")

  defp catalog_value(%{monthly_ocr_documents: limit}, :monthly_ocr_documents),
    do: gettext("%{count} per month", count: limit)

  defp catalog_value(%{monthly_assistant_questions: :unlimited}, :monthly_assistant_questions), do: gettext("unlimited")

  defp catalog_value(%{monthly_assistant_questions: limit}, :monthly_assistant_questions),
    do: ngettext("%{count} question a month", "%{count} questions a month", limit)

  defp catalog_value(%{limits: limits}, limited) when is_map_key(limits, limited) do
    case limits[limited] do
      :unlimited -> gettext("unlimited")
      limit -> Integer.to_string(limit)
    end
  end

  defp catalog_value(%{features: features}, feature), do: feature in features
end
