defmodule Firmowid.Invoicing.Services.CounterpartyDetection do
  @moduledoc """
  Finds the buyers of issued sales invoices and the sellers of cost invoices that
  have no counterparty yet and proposes, for each of them, either an existing
  counterparty to link or a new one prefilled from the invoices and the public
  registers: the VAT white list, or GUS for a NIP the white list does not know.

  Buyers and sellers are grouped by PESEL, by tax ID (with country and type) or,
  without either, by a name stripped of legal forms, so a company that both buys
  and sells is one group. Sellers are companies; a seller read from a document has
  no country, so a valid Polish NIP counts as Polish. An existing counterparty
  matches by the same identifier, or by the same stripped name when neither side
  has a conflicting identifier.
  """

  alias Firmowid.Core.Nip
  alias Firmowid.Core.Services.GusApiClient
  alias Firmowid.Core.Services.VatApiClient
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Changes.MergeDuplicate
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyProposalCleanup
  alias Firmowid.LLM
  alias Firmowid.Scope

  require Ash.Query

  @type registry :: %{
          name: String.t(),
          address: String.t() | nil,
          vat_status: String.t() | nil,
          source: :white_list | :gus
        }
  @type invoice :: %{id: String.t(), kind: :sales | :cost, number: String.t() | nil}
  @type group :: %{
          optional(:overrides) => map(),
          key: String.t(),
          buyer: map(),
          invoices: [invoice()],
          last_issue_date: Date.t() | nil,
          last_from_ksef?: boolean(),
          totals: [Money.t()],
          match: %{counterparty: Counterparty.t(), reason: :identifier | :name} | nil,
          registry: registry() | nil,
          cleaned: CounterpartyProposalCleanup.result() | nil
        }

  @buyer_fields ~w(type tax_id pesel full_name given_name surname display_name address country
                   is_different_mail_address mail_address mail_country email phone)a

  # Longest forms first so "sp. z o.o." is not left as "sp." after removing "z o.o.".
  @legal_forms [
    "spółka z ograniczoną odpowiedzialnością",
    "spółka komandytowo-akcyjna",
    "spółka komandytowa",
    "spółka jawna",
    "spółka akcyjna",
    "sp. z o.o.",
    "sp. z o. o.",
    "sp.z o.o.",
    "sp. k.",
    "sp.k.",
    "sp. j.",
    "sp.j.",
    "s.a.",
    "inc.",
    "inc",
    "ltd.",
    "ltd",
    "llc",
    "gmbh",
    "s.r.o.",
    "b.v.",
    "ab"
  ]

  # Compiled once: a pattern per legal form would run twenty-two Unicode regexes over
  # every name, and one alternation scans it a single time.
  @legal_forms_alternation @legal_forms
                           |> Enum.sort_by(&String.length/1, :desc)
                           |> Enum.map_join("|", &Regex.escape/1)

  @legal_form_anywhere Regex.compile!(
                         "(^|[\\s,])(?:#{@legal_forms_alternation})(?=$|[\\s,])",
                         "iu"
                       )
  @legal_form_at_end Regex.compile!("[\\s,]+(?:#{@legal_forms_alternation})[\\s,.]*$", "iu")

  # Model calls one page load may start; the rest are generated on later loads,
  # buyers with the most invoices first.
  @generation_limit 25

  @doc "Groups the unlinked buyers of issued invoices and sellers of cost invoices, most invoices first."
  @spec list(Scope.t()) :: [group()]
  def list(%Scope{} = scope) do
    groups =
      scope
      |> unlinked_invoices()
      |> Enum.group_by(& &1.group_key)

    # Nothing to match, so a page without proposals pays nothing for the index.
    if Enum.empty?(groups) do
      []
    else
      counterparties = saved_counterparties(scope)

      index = index_counterparties(counterparties)

      groups
      |> Enum.map(fn {key, entries} -> build_group(key, entries, index) end)
      |> Enum.sort_by(&{-length(&1.invoices), &1.buyer.label})
    end
  end

  # Names at least this alike (Jaro distance) may be one company typed twice.
  @similar_name 0.92

  @doc """
  Finds the saved counterparties, archived ones too, that the given one may duplicate: the one with
  the same identifier, which the database would reject, and those with a similar name.
  """
  @spec duplicates(Counterparty.t(), Scope.t()) :: %{
          same: Counterparty.t() | nil,
          similar: [Counterparty.t()]
        }
  def duplicates(%Counterparty{} = given, %Scope{} = scope) do
    saved = scope |> saved_counterparties() |> Enum.reject(&(&1.id == given.id))

    names = saved_names(given)

    %{
      same: Enum.find(saved, &same_identifier?(&1, given)),
      similar:
        Enum.filter(saved, fn counterparty ->
          Enum.any?(saved_names(counterparty), &similar_to_any?(&1, names))
        end)
    }
  end

  @doc """
  Pairs the counterparties that are probably one client saved twice: of the same type, with the same
  or a very similar name, where one has no number of its own (`MergeDuplicate.check/2`). The second
  of a pair is the one without a number.
  """
  @spec duplicate_pairs([Counterparty.t()]) :: [{Counterparty.t(), Counterparty.t()}]
  def duplicate_pairs(counterparties) do
    {numbered, unnumbered} =
      counterparties
      |> Enum.map(&{&1, saved_names(&1)})
      |> Enum.split_with(fn {counterparty, _names} -> MergeDuplicate.numbered?(counterparty) end)

    among_unnumbered =
      for {one, index} <- Enum.with_index(unnumbered),
          other <- Enum.drop(unnumbered, index + 1),
          do: {one, other}

    pairs = for(one <- numbered, other <- unnumbered, do: {one, other}) ++ among_unnumbered

    for {{one, _names} = named, {other, _other_names} = other_named} <- pairs,
        one_client?(named, other_named),
        do: {one, other}
  end

  @doc "Those of the counterparties that `duplicate_pairs/1` would pair with the given one."
  @spec duplicates_among(Counterparty.t(), [Counterparty.t()]) :: [Counterparty.t()]
  def duplicates_among(counterparty, counterparties) do
    named = {counterparty, saved_names(counterparty)}
    Enum.filter(counterparties, &one_client?(named, {&1, saved_names(&1)}))
  end

  defp one_client?({one, names}, {other, other_names}) do
    MergeDuplicate.check(one, other) == :ok and
      Enum.any?(other_names, &same_client_name?(&1, names, one.type))
  end

  # People often differ by one letter (Kowalski and Kowalska), and units by a number ("Szkoła nr 5"
  # and "nr 6"), so those names must be the same.
  defp same_client_name?(name, names, :individual), do: name in names

  defp same_client_name?(name, names, _company),
    do: Enum.any?(names, &(&1 == name or (digits(&1) == digits(name) and similar_to_any?(name, [&1]))))

  defp digits(name), do: Regex.scan(~r/\d+/, name)

  # A merged counterparty gave its data to another one, which stands for it.
  defp saved_counterparties(scope) do
    %{status: :all}
    |> Invoicing.list_counterparties!(load: [:display_label], scope: scope)
    |> Enum.filter(&is_nil(&1.merged_into_id))
  end

  defp same_identifier?(saved, given) do
    (given.normalized_tax_id != nil and saved.normalized_tax_id == given.normalized_tax_id and
       saved.country == given.country) or
      (given.pesel != nil and saved.pesel == given.pesel) or
      (given.internal_id != nil and saved.internal_id == given.internal_id)
  end

  defp similar_to_any?(name, names), do: Enum.any?(names, &(String.jaro_distance(name, &1) >= @similar_name))

  defp saved_names(counterparty) do
    [
      counterparty.full_name,
      counterparty.display_name,
      Enum.join(Enum.reject([counterparty.given_name, counterparty.surname], &is_nil/1), " ")
    ]
    |> Enum.map(&normalize_name/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # Identifiers and names are normalized once per counterparty, and the index
  # keeps the query position so the earliest match still wins.
  defp index_counterparties(counterparties) do
    counterparties
    |> Enum.with_index()
    |> Enum.group_by(fn {counterparty, _position} ->
      {counterparty.type, counterparty.country}
    end)
    |> Map.new(fn {bucket_key, entries} -> {bucket_key, index_bucket(entries)} end)
  end

  # The first counterparty of the query order owns a key.
  defp index_bucket(entries) do
    Enum.reduce(entries, %{}, fn {counterparty, _position} = entry, bucket ->
      Enum.reduce(entry_keys(counterparty), bucket, fn key, bucket ->
        Map.put_new(bucket, key, entry)
      end)
    end)
  end

  # A counterparty without an identifier gets a second name key, so a buyer that
  # has one can still match it by name; a buyer without one uses the plain name.
  defp entry_keys(counterparty) do
    identifier = identifier(counterparty)
    names = normalized_names(counterparty)

    if identifier do
      [{:identifier, identifier} | Enum.map(names, &{:name, &1})]
    else
      Enum.flat_map(names, &[{:name, &1}, {:name_without_id, &1}])
    end
  end

  defp normalized_names(counterparty) do
    [counterparty.full_name, counterparty.display_label]
    |> Enum.map(&normalize_name/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # Newest first, so each group's first entry is its latest invoice.
  defp unlinked_invoices(scope) do
    sales =
      %{submission: :confirmed, documents: true}
      |> SalesInvoice.query_to_list(scope: scope)
      |> Ash.Query.filter(is_nil(counterparty_id))
      |> Ash.Query.load(:amount)
      |> then(&SalesInvoice.list!(query: &1, scope: scope))
      |> Enum.map(&sales_entry/1)

    costs =
      %{}
      |> CostInvoice.query_to_list(scope: scope)
      |> Ash.Query.filter(is_nil(counterparty_id))
      |> Ash.Query.select(
        ~w(invoice_identifier issue_date amount invoice_type ksef_number seller seller_display_name seller_nip
           seller_country_code seller_address seller_email seller_phone)a
      )
      |> then(&CostInvoice.list!(query: &1, scope: scope))
      |> Enum.map(&cost_entry/1)

    Enum.sort_by(sales ++ costs, &(&1.issue_date || ~D[0001-01-01]), {:desc, Date})
  end

  defp sales_entry(invoice) do
    party = buyer(invoice)

    %{
      id: invoice.id,
      kind: :sales,
      number: invoice.invoice_number,
      issue_date: invoice.issue_date,
      amount: invoice.amount,
      ksef?: true,
      party: party,
      group_key: group_key(party)
    }
  end

  defp cost_entry(invoice) do
    party = seller(invoice)

    %{
      id: invoice.id,
      kind: :cost,
      number: invoice.invoice_identifier,
      issue_date: invoice.issue_date,
      # Costs are stored negative, and a correction that lowers one positive. An overpaid invoice
      # does not state its cost (FIR-698).
      amount: if(!CostInvoice.overpaid_earlier?(invoice), do: Money.negate!(invoice.amount)),
      ksef?: not is_nil(invoice.ksef_number),
      party: party,
      group_key: group_key(party)
    }
  end

  @doc "The buyer groups skipped on the list, by group key."
  @spec skipped(Scope.t()) :: %{String.t() => Invoicing.SkippedCounterpartySuggestion.t()}
  def skipped(%Scope{} = scope) do
    [scope: scope]
    |> Invoicing.list_skipped_counterparty_suggestions!()
    |> Map.new(&{&1.group_key, &1})
  end

  @doc """
  The buyer groups waiting for a decision: all of them but the skipped ones. The list of
  counterparties counts them beside "New counterparties".
  """
  @spec waiting_count(Scope.t()) :: %{waiting: non_neg_integer(), skipped: non_neg_integer()}
  def waiting_count(%Scope{} = scope) do
    skipped = skipped(scope)

    # Only the group keys matter here, so the groups are not matched to counterparties.
    {waiting, skipped_keys} =
      scope
      |> unlinked_invoices()
      |> Enum.map(& &1.group_key)
      |> Enum.uniq()
      |> Enum.split_with(&(not Map.has_key?(skipped, &1)))

    %{waiting: length(waiting), skipped: length(skipped_keys)}
  end

  @doc """
  Looks up the Polish NIPs of the groups in the VAT white list, 30 per
  request, and those it does not know in GUS, one by one. Returns the registry
  data by group key.
  """
  @spec registry_data([group()]) :: {:ok, %{String.t() => registry()}} | {:error, term()}
  def registry_data(groups) do
    nips = for group <- groups, nip = registry_nip(group), do: {nip, group.key}

    nips
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.chunk_every(30)
    |> Enum.reduce_while({:ok, []}, fn batch, {:ok, found} ->
      case VatApiClient.fetch_by_nips(batch) do
        {:ok, subjects} -> {:cont, {:ok, subjects ++ found}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, subjects} ->
        white_list = Map.new(subjects, &{&1["nip"], white_list_entry(&1)})

        missing =
          nips
          |> Enum.map(&elem(&1, 0))
          |> Enum.uniq()
          |> Enum.reject(&Map.has_key?(white_list, &1))

        with {:ok, gus} <- gus_entries(missing) do
          by_nip = Map.merge(white_list, gus)
          {:ok, for({nip, key} <- nips, entry = by_nip[nip], into: %{}, do: {key, entry})}
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp white_list_entry(subject) do
    %{
      name: subject["name"],
      address: subject["workingAddress"] || subject["residenceAddress"],
      vat_status: subject["statusVat"],
      source: :white_list
    }
  end

  # A company, foundation or association outside VAT is missing from the white list.
  defp gus_entries(nips) do
    Enum.reduce_while(nips, {:ok, %{}}, fn nip, {:ok, found} ->
      case GusApiClient.find_by_nip(nip) do
        {:ok, nil} ->
          {:cont, {:ok, found}}

        {:ok, entity} ->
          entry = %{
            name: entity."Nazwa",
            address: GusApiClient.address(entity),
            vat_status: nil,
            source: :gus
          }

          {:cont, {:ok, Map.put(found, nip, entry)}}

        # A missing key too, or the page would tell the company is in no register.
        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  @doc """
  Returns the cleaned-up proposal of each group by key. Stored proposals are
  reused while the invoice and register data they came from stay the same; the
  rest are generated by the model and stored, at most #{@generation_limit} per call.
  Groups not generated yet or whose cleanup failed are left out, and none is
  generated before the company accepts the legal texts (`Firmowid.LLM.allowed?/1`).
  """
  @spec cleaned_proposals([group()], %{String.t() => registry()}, Scope.t()) ::
          %{String.t() => CounterpartyProposalCleanup.result()}
  def cleaned_proposals(groups, registry, scope) do
    # A list in group order, so the generation limit keeps the buyers with the most invoices.
    inputs = Enum.map(groups, &{&1.key, cleanup_input(&1, registry[&1.key])})

    stored =
      inputs
      |> Enum.map(&elem(&1, 0))
      |> Invoicing.list_counterparty_proposals!(scope: scope)
      |> Map.new(&{&1.group_key, &1})

    {fresh, missing} =
      Enum.split_with(inputs, fn {key, input} ->
        hash = source_hash(input)
        match?(%{source_hash: ^hash}, stored[key])
      end)

    missing = if(LLM.allowed?(scope.tenant), do: missing, else: [])

    generated =
      missing
      |> Enum.take(@generation_limit)
      |> Task.async_stream(
        fn {key, input} ->
          with %{} = cleaned <-
                 CounterpartyProposalCleanup.clean(input, %{organization_id: scope.tenant}) do
            Invoicing.record_counterparty_proposal!(
              Map.merge(cleaned, %{group_key: key, source_hash: source_hash(input)}),
              scope: scope
            )

            {key, cleaned}
          end
        end,
        max_concurrency: 8,
        timeout: 90_000,
        on_timeout: :kill_task
      )
      |> Enum.flat_map(fn
        {:ok, {key, cleaned}} -> [{key, cleaned}]
        _failed -> []
      end)

    fresh
    |> Map.new(fn {key, _input} ->
      {key, Map.take(stored[key], [:display_name, :full_name, :given_name, :surname, :address])}
    end)
    |> Map.merge(Map.new(generated))
  end

  defp cleanup_input(group, registry) do
    %{
      type: group.buyer.type,
      full_name: group.buyer.full_name,
      given_name: group.buyer.given_name,
      surname: group.buyer.surname,
      tax_id: group.buyer.tax_id,
      country: group.buyer.country,
      address: group.buyer.address,
      registry_name: registry && registry.name,
      registry_address: registry && registry.address
    }
  end

  defp source_hash(input), do: input |> :erlang.phash2() |> Integer.to_string()

  @doc """
  The NIP to look up in the public registers: Polish companies with a valid NIP that are
  buyers. A seller known only from cost invoices is not looked up: its invoices carry its
  registered data, and the white list allows few requests a day.
  """
  @spec registry_nip(group()) :: String.t() | nil
  def registry_nip(%{buyer: %{type: :company, country: "PL", tax_id: tax_id}, invoices: invoices})
      when is_binary(tax_id) do
    if Nip.valid?(tax_id) and Enum.any?(invoices, &(&1.kind == :sales)),
      do: Nip.normalize_digits(tax_id)
  end

  def registry_nip(_group), do: nil

  @doc """
  The attributes of the counterparty proposed for a group: the latest invoice's
  buyer, completed from the public registers, with the legal form dropped from the display name.
  Fields the user corrected come in the group's optional `:overrides`.
  """
  @spec proposed_attributes(group()) :: map()
  def proposed_attributes(%{buyer: buyer, registry: registry} = group) do
    full_name = present(buyer.full_name) || (registry && registry.name)

    buyer
    |> Map.take(@buyer_fields)
    |> Map.merge(%{
      full_name: full_name,
      address: present(buyer.address) || (registry && registry.address),
      display_name: display_name(buyer, full_name)
    })
    |> Map.merge(cleaned_fields(group))
    |> Map.merge(Map.get(group, :overrides, %{}))
    |> without_eu_vat_prefix()
    |> Map.reject(fn {_field, value} -> value in [nil, ""] end)
  end

  # A counterparty keeps its country apart, so its EU VAT number is stored without
  # the prefix invoices often carry (SE123456789001 fails the 12-character rule).
  # Polish NIPs may keep PL, which the NIP validation accepts.
  defp without_eu_vat_prefix(%{tax_id: tax_id, country: country} = attributes)
       when is_binary(tax_id) and country != "PL" do
    if country in CountryCodes.eu_countries_with_aliases() do
      prefix = if country == "GR", do: "EL", else: country
      %{attributes | tax_id: String.replace(tax_id, ~r/^\s*#{prefix}[\s-]*/i, "")}
    else
      attributes
    end
  end

  defp without_eu_vat_prefix(attributes), do: attributes

  defp cleaned_fields(%{cleaned: nil}), do: %{}

  defp cleaned_fields(%{cleaned: cleaned}), do: Map.reject(cleaned, fn {_field, value} -> is_nil(value) end)

  # People are shown by their names, so only companies get a short display name.
  defp display_name(%{type: :company} = buyer, full_name), do: short_name(present(buyer.display_name) || full_name)

  defp display_name(buyer, _full_name), do: present(buyer.display_name)

  @doc "Links every invoice of the group to the counterparty, all or none."
  @spec link(group(), String.t(), Scope.t()) :: :ok | {:error, term()}
  def link(group, counterparty_id, scope) do
    case Ash.transact(
           [SalesInvoice, CostInvoice],
           fn -> link_invoices(group, counterparty_id, scope) end,
           tenant: scope.tenant
         ) do
      {:ok, :ok} -> :ok
      {:error, _error} = error -> error
    end
  end

  @doc "Creates the proposed counterparty and links the group's invoices to it, all or none."
  @spec create_and_link(group(), Scope.t()) :: {:ok, Counterparty.t()} | {:error, term()}
  def create_and_link(group, scope) do
    Ash.transact(
      [Counterparty, SalesInvoice, CostInvoice],
      fn ->
        with {:ok, counterparty} <-
               Invoicing.create_counterparty(proposed_attributes(group),
                 scope: scope,
                 context: %{analytics_source: :suggestion}
               ),
             :ok <- link_invoices(group, counterparty.id, scope) do
          counterparty
        end
      end,
      tenant: scope.tenant
    )
  end

  # A new counterparty has already linked the invoices that carry its identifiers.
  defp link_invoices(group, counterparty_id, scope) do
    Enum.reduce_while(group.invoices, :ok, fn %{id: id, kind: kind}, :ok ->
      with {:ok, invoice} <- get_invoice(kind, id, scope),
           {:ok, _invoice} <- link_invoice(invoice, counterparty_id, scope) do
        {:cont, :ok}
      else
        {:error, _error} = error -> {:halt, error}
      end
    end)
  end

  defp get_invoice(:sales, id, scope), do: Invoicing.get_sales_invoice(id, scope: scope)
  defp get_invoice(:cost, id, scope), do: Invoicing.get_cost_invoice(id, scope: scope)

  defp link_invoice(%{counterparty_id: counterparty_id} = invoice, counterparty_id, _scope), do: {:ok, invoice}

  defp link_invoice(%SalesInvoice{} = invoice, counterparty_id, scope),
    do: Invoicing.link_sales_invoice_counterparty(invoice, counterparty_id, scope: scope)

  defp link_invoice(%CostInvoice{} = invoice, counterparty_id, scope),
    do: Invoicing.link_cost_invoice_counterparty(invoice, counterparty_id, scope: scope)

  @doc "Removes legal forms and punctuation, for comparing names."
  @spec normalize_name(String.t() | nil) :: String.t() | nil
  def normalize_name(nil), do: nil

  def normalize_name(name) do
    name
    |> String.downcase()
    |> strip_legal_forms()
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
    |> present()
  end

  defp group_key(party) do
    cond do
      pesel = IdentifierNormalization.normalize_pesel(party.pesel) ->
        "pesel:#{pesel}"

      tax_id = identifier(%{party | pesel: nil}) ->
        "tax:#{party.country}:#{party.type}:#{tax_id}"

      true ->
        "name:#{party.country}:#{party.type}:#{normalize_name(party.label)}"
    end
  end

  # The buyer data of a sales invoice was typed for this firm, so it wins over a seller's.
  defp build_group(key, [latest | _] = entries, index) do
    buyer = Enum.find(entries, latest, &(&1.kind == :sales)).party

    %{
      key: key,
      buyer: buyer,
      invoices: Enum.map(entries, &Map.take(&1, [:id, :kind, :number])),
      last_issue_date: latest.issue_date,
      last_from_ksef?: latest.ksef?,
      # Sales and costs of one firm add up to neither a turnover nor a balance.
      totals: if(length(Enum.uniq_by(entries, & &1.kind)) == 1, do: totals(entries), else: []),
      match: match(buyer, index),
      registry: nil,
      cleaned: nil
    }
  end

  defp buyer(invoice) do
    %{
      label: buyer_label(invoice),
      type: invoice.buyer_type,
      # Placeholders like "-" mean the invoice had no identifier.
      tax_id: if(invoice.buyer_id && invoice.buyer_id =~ ~r/[[:alnum:]]/u, do: invoice.buyer_id),
      pesel: invoice.buyer_pesel,
      full_name: invoice.buyer_full_name,
      given_name: invoice.buyer_given_name,
      surname: invoice.buyer_surname,
      display_name: invoice.buyer_display_name,
      address: invoice.buyer_address,
      country: invoice.buyer_country,
      is_different_mail_address: invoice.buyer_is_different_mail_address,
      mail_address: invoice.buyer_mail_address,
      mail_country: invoice.buyer_mail_country,
      email: invoice.buyer_email,
      phone: invoice.buyer_phone
    }
  end

  # A seller is a company. Without a country, as when read from a document, a valid
  # Polish NIP counts as Polish; other sellers leave the country to the user.
  defp seller(invoice) do
    tax_id =
      if invoice.seller_nip && invoice.seller_nip =~ ~r/[[:alnum:]]/u, do: invoice.seller_nip

    %{
      label: present(invoice.seller_display_name) || present(invoice.seller) || "",
      type: :company,
      tax_id: tax_id,
      pesel: nil,
      full_name: invoice.seller,
      given_name: nil,
      surname: nil,
      display_name: invoice.seller_display_name,
      address: invoice.seller_address,
      country: present(invoice.seller_country_code) || if(tax_id && Nip.valid?(tax_id), do: "PL"),
      is_different_mail_address: false,
      mail_address: nil,
      mail_country: nil,
      email: invoice.seller_email,
      phone: invoice.seller_phone
    }
  end

  defp buyer_label(invoice) do
    present(invoice.buyer_display_name) || present(invoice.buyer_full_name) ||
      String.trim("#{invoice.buyer_given_name} #{invoice.buyer_surname}")
  end

  # With an amount unknown there is no total.
  defp totals(invoices) do
    amounts = Enum.map(invoices, & &1.amount)

    if Enum.any?(amounts, &is_nil/1) do
      []
    else
      amounts
      |> Enum.group_by(& &1.currency)
      |> Enum.map(fn {_currency, amounts} -> Enum.reduce(amounts, &Money.add!/2) end)
    end
  end

  # A seller of unknown country may match a counterparty of any.
  defp match(buyer, index) do
    buyer_name = normalize_name(buyer.label)

    matches =
      for {{type, country}, bucket} <- index,
          type == buyer.type and (is_nil(buyer.country) or country == buyer.country),
          match = bucket_match(bucket, buyer, country, buyer_name),
          do: match

    # An identifier beats any name match; the query position breaks ties.
    case Enum.min_by(matches, &match_rank/1, fn -> nil end) do
      nil -> nil
      {reason, {counterparty, _position}} -> %{counterparty: counterparty, reason: reason}
    end
  end

  defp match_rank({reason, {_counterparty, position}}), do: {reason != :identifier, position}

  # The identifier is compared in the bucket's country: a seller of unknown
  # country may carry, or omit, its country prefix on the invoice.
  defp bucket_match(bucket, buyer, country, buyer_name) do
    buyer_identifier = identifier(%{buyer | country: country})

    cond do
      entry = buyer_identifier && Map.get(bucket, {:identifier, buyer_identifier}) ->
        {:identifier, entry}

      buyer_identifier ->
        match_by_name(bucket, :name_without_id, buyer_name)

      true ->
        match_by_name(bucket, :name, buyer_name)
    end
  end

  defp match_by_name(bucket, key, name) do
    case Map.get(bucket, {key, name}) do
      nil -> nil
      entry -> {:name, entry}
    end
  end

  defp identifier(%{pesel: pesel, tax_id: tax_id, country: country}) do
    case IdentifierNormalization.normalize_pesel(pesel) do
      nil ->
        tax_id |> IdentifierNormalization.normalize_tax_id() |> without_country_prefix(country)

      pesel ->
        {:pesel, pesel}
    end
  end

  # EU VAT numbers are written with or without the country prefix (BE0123456789
  # and 0123456789); Greece uses EL.
  defp without_country_prefix(nil, _country), do: nil

  defp without_country_prefix(tax_id, country) do
    prefix = if country == "GR", do: "EL", else: country

    case tax_id do
      ^prefix <> rest when rest != "" -> rest
      tax_id -> tax_id
    end
  end

  defp short_name(nil), do: nil

  # Drops legal forms only from the end ("ACME LOGISTYKA SPÓŁKA Z O.O. SPÓŁKA KOMANDYTOWA"),
  # so "Example Corp, Inc d/b/a Brand" keeps its middle.
  defp short_name(full_name) do
    stripped = Regex.replace(@legal_form_at_end, full_name, "")

    case stripped do
      ^full_name -> full_name |> String.replace(~r/[\s,]+$/u, "") |> capitalize() |> present()
      shorter -> short_name(shorter)
    end
  end

  # Names written in capitals ("ACME", "ACME LOGISTYKA") read as "Acme" and
  # "Acme Logistyka"; words of up to three letters stay as acronyms ("10 ABC").
  defp capitalize(name) do
    if name == String.upcase(name) do
      name
      |> String.split(" ")
      |> Enum.map_join(" ", fn word ->
        if String.length(word) <= 3, do: word, else: String.capitalize(word)
      end)
    else
      name
    end
  end

  defp strip_legal_forms(name) do
    @legal_form_anywhere
    |> Regex.replace(name, " ")
    |> String.replace(~r/\s+/u, " ")
  end

  defp present(nil), do: nil

  defp present(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
