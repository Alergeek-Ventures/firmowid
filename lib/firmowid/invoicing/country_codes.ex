defmodule Firmowid.Invoicing.CountryCodes do
  @moduledoc """
  Provides country code validation and EU country identification
  based on KSeF XSD schemas (KodyKrajow_v10-0E.xsd and schemat.xsd).

  Uses ex_cldr_territories for country names in the interface language.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Cldr.Territory

  # All valid ISO country codes from KodyKrajow_v10-0E.xsd
  # Note: Greece uses EL (not GR) in official KSeF, but we accept both and normalize
  @valid_country_codes ~w(
    AF AX AL DZ AD AO AI AQ AG AN SA AR AM AW AU AT AZ BS BH BD BB BE BZ BJ BM
    BT BY BO BQ BA BW BR BN IO BG BF BI XC CL CN HR CW CY TD ME DK DM DO DJ EG
    EC ER EE ET FK FJ PH FI FR TF GA GM GH GI GR GD GL GE GU GG GY GF GP GT GN
    GQ GW HT ES HN HK IN ID IQ IR IE IS IL JM JP YE JE JO KY KH CM CA QA KZ KE
    KG KI CO KM CG CD KP XK CR CU KW LA LS LB LR LY LI LT LV LU MK MG YT MO MW
    MV MY ML MT MP MA MQ MR MU MX XL FM UM MD MC MN MS MZ MM NA NR NP NL DE NE
    NG NI NU NF NO NC NZ PS OM PK PW PA PG PY PE PN PF PL GS PT PR CF CZ KR ZA
    RE RU RO RW EH BL KN LC MF VC SV WS AS SM SN RS SC SL SG SK SI SO LK PM US
    SZ SD SS SR SJ SH SY CH SE TJ TH TW TZ TG TK TO TT TN TR TM TV UG UA UY UZ
    VU WF VA HU VE GB VN IT TL CI BV CX IM SX CK VI VG HM CC MH FO SB ST TC ZM
    CV ZW AE XI EL
  )

  # EU country codes from schemat.xsd TKodyKrajowUE
  # Note: XI is Northern Ireland (special status post-Brexit)
  @eu_country_codes ~w(
    AT BE BG CY CZ DK EE FI FR DE EL HR HU IE IT LV LT LU MT NL PL PT RO SK SI
    ES SE XI
  )

  # KSeF codes without their own CLDR territory, named in `country_name/1`
  # EL -> GR (Greece uses EL in KSeF but GR in ISO/CLDR)
  # XI -> Northern Ireland (special post-Brexit status)
  # XC, XL -> KSeF-specific codes without CLDR equivalents
  # AN -> Netherlands Antilles, which CLDR names after its successor Curaçao (CW)
  @special_codes ~w(AN EL XI XC XL)

  # The number each country identifies private individuals by for tax, under the name people
  # there know it by, after the OECD TIN country sheets (oecd.org, "Tax Identification Numbers").
  # A country missing here falls back to a generic label.
  @personal_id_names %{
    "PL" => "PESEL",
    "BG" => "EGN",
    "CH" => "AHV-Nummer",
    "CZ" => "Rodné číslo",
    "DE" => "Steuer-ID",
    "DK" => "CPR-nummer",
    "EE" => "Isikukood",
    "EL" => "AFM",
    "ES" => "NIF",
    "FI" => "Henkilötunnus",
    "FR" => "Numéro fiscal",
    "GB" => "National Insurance number",
    "HR" => "OIB",
    "HU" => "Adóazonosító jel",
    "IE" => "PPS number",
    "IT" => "Codice fiscale",
    "LT" => "Asmens kodas",
    "LU" => "Matricule",
    "LV" => "Personas kods",
    "NL" => "BSN",
    "NO" => "Fødselsnummer",
    "PT" => "NIF",
    "RO" => "CNP",
    "SE" => "Personnummer",
    "SI" => "Davčna številka",
    "SK" => "Rodné číslo",
    "UA" => "RNOKPP",
    "US" => "SSN"
  }

  # Compile-time map from string codes to atoms, ensuring all territory atoms exist
  # in the VM before any runtime call to String.to_existing_atom/1.
  @territory_atoms Map.new(@valid_country_codes -- @special_codes, fn code ->
                     {code, String.to_atom(code)}
                   end)

  @spec all_countries() :: [String.t()]
  def all_countries, do: @valid_country_codes

  @doc """
  EU country codes including the GR alias for Greece.

  Used in Ash `expr()` calculations where the country field may contain
  either "EL" (KSeF standard) or "GR" (ISO standard) for Greece.
  """
  @spec eu_countries_with_aliases() :: [String.t()]
  def eu_countries_with_aliases, do: @eu_country_codes ++ ["GR"]

  @doc """
  The countries, with the GR alias, whose company may be identified by a tax ID other than its
  EU VAT number (FA(3) `KodKraju`+`NrID`): every EU country but Poland, where a company has a NIP.
  Elsewhere that kind follows from the country alone.
  """
  @spec other_tax_id_countries() :: [String.t()]
  def other_tax_id_countries, do: eu_countries_with_aliases() -- ["PL"]

  @spec valid_country?(String.t() | nil) :: boolean()
  def valid_country?(code) when is_binary(code) do
    code in @valid_country_codes
  end

  def valid_country?(_), do: false

  @spec eu_country?(String.t() | nil) :: boolean()
  def eu_country?(code) when is_binary(code) do
    normalize(code) in @eu_country_codes
  end

  def eu_country?(_), do: false

  @spec normalize(String.t() | nil) :: String.t() | nil
  def normalize("GR"), do: "EL"
  def normalize(code), do: code

  @doc """
  Determines the tax ID type based on country and entity characteristics.

  This is the single source of truth for determining what kind of tax identifier
  is expected for a given country/entity combination. Used by both `Counterparty`
  and `SalesInvoice` modules.

  ## Parameters

    * `country` - ISO country code (e.g., "PL", "US", "DE")
    * `pesel` - PESEL number for Polish individuals (optional)
    * `entity_type` - `:individual` or `:company` (optional, defaults to nil)
    * `other_tax_id?` - whether a company in another EU country is identified by a tax ID
      other than its EU VAT number (FA(3) `KodKraju`+`NrID`), which its country alone
      would not tell (optional, defaults to false)

  ## Returns

    * `:no_id` - No tax ID required (individuals, with or without PESEL)
    * `:nip` - Polish NIP required (10-digit tax ID)
    * `:eu_vat` - EU VAT number required
    * `:optional_id` - Tax ID is optional (e.g., US companies)
    * `:other_id` - Some form of tax ID required (other non-EU countries)

  """
  @spec tax_id_type(String.t() | nil, String.t() | nil, atom() | nil, boolean()) ::
          :nip | :eu_vat | :other_id | :optional_id | :no_id
  def tax_id_type(country, pesel, entity_type \\ nil, other_tax_id? \\ false) do
    cond do
      # Individual with PESEL - no tax ID required
      not is_nil(pesel) and pesel != "" -> :no_id
      # Individual without PESEL, in any country - no tax ID required: a consumer has none
      # and KSeF accepts `BrakID` for them
      entity_type == :individual -> :no_id
      # Polish company - requires NIP
      country == "PL" -> :nip
      # EU company without an EU VAT number, identified by its country's other tax ID
      other_tax_id? == true -> :other_id
      # EU company/individual - requires VAT-EU
      eu_country?(country) -> :eu_vat
      # US - tax ID is optional (no universal business identifier exists)
      country == "US" -> :optional_id
      # Other non-EU - requires some form of ID
      true -> :other_id
    end
  end

  @doc """
  Returns country options for select inputs, ordered by how often Polish companies need them.

  Poland comes first, followed by an EU group and a group with the remaining countries, each
  sorted alphabetically by Polish name. An option is a `{display_name, code}` tuple with the
  KSeF-compatible code, its name led by the country's flag, and a group is a
  `{group_name, options}` tuple. Aliases that `normalize/1` replaces, such as GR, are left out.
  """
  @spec country_options() :: [{String.t(), String.t() | [{String.t(), String.t()}]}]
  def country_options do
    {eu_codes, other_codes} =
      @valid_country_codes
      |> Enum.reject(&(&1 == "PL" or normalize(&1) != &1))
      |> Enum.split_with(&(&1 in @eu_country_codes))

    [
      {flagged_name("PL"), "PL"},
      {pgettext("country group", "European Union"), sorted_options(eu_codes)},
      {pgettext("country group", "Other countries"), sorted_options(other_codes)}
    ]
  end

  defp sorted_options(codes) do
    codes
    |> Enum.sort_by(&polish_sort_key(country_name(&1)))
    |> Enum.map(&{flagged_name(&1), &1})
  end

  defp flagged_name(code), do: "#{flag(code)} #{country_name(code)}"

  # Byte order would put "Łotwa" after "Włochy". Polish letters with diacritics follow their
  # base letter, so they are mapped to the base letter and a character sorted after "z".
  @polish_letters %{
    "ą" => "a~",
    "ć" => "c~",
    "ę" => "e~",
    "ł" => "l~",
    "ń" => "n~",
    "ó" => "o~",
    "ś" => "s~",
    "ź" => "z~",
    "ż" => "z~~"
  }

  defp polish_sort_key(name) do
    name
    |> String.downcase()
    |> String.graphemes()
    |> Enum.map_join(&Map.get(@polish_letters, &1, &1))
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
  end

  @doc """
  Returns the emoji flag of a country code, with KSeF's EL for Greece, XI for Northern Ireland
  and XC/XL for Ceuta and Melilla. The Netherlands Antilles no longer have one.
  """
  @spec flag(String.t()) :: String.t()
  def flag("EL"), do: flag("GR")
  def flag("XI"), do: "🇬🇧"
  def flag(code) when code in ["XC", "XL"], do: "🇪🇦"
  def flag("AN"), do: "🏳️"

  def flag(code) when is_binary(code) do
    code
    |> String.upcase()
    |> String.to_charlist()
    |> Enum.map(&(&1 + 127_397))
    |> List.to_string()
  rescue
    _error -> "🏳️"
  end

  @doc """
  Returns the name of a country code in the interface language.

  Uses CLDR territories for standard ISO codes, with fallbacks for
  KSeF-specific codes (EL for Greece, XI for Northern Ireland, etc.).
  """
  @spec country_name(String.t()) :: String.t()
  def country_name("EL"), do: country_name("GR")
  def country_name("AN"), do: gettext("Netherlands Antilles")
  def country_name("XI"), do: gettext("Northern Ireland")
  def country_name("XC"), do: gettext("Ceuta")
  def country_name("XL"), do: gettext("Melilla")

  def country_name(code) when is_binary(code) do
    case Territory.from_territory_code(@territory_atoms[code]) do
      {:ok, name} -> name
      _other -> code
    end
  end

  @doc """
  Whether a private individual from the country is identified by PESEL: one in Poland, or one
  whose country is not chosen yet. An individual abroad gives their own country's number.
  """
  @spec pesel_country?(String.t() | nil) :: boolean()
  def pesel_country?(country), do: country in [nil, "", "PL"]

  @doc """
  The name of the number a private individual from the country is identified by, such as
  "Steuer-ID" in Germany, or nil for a country without a known name.
  """
  @spec personal_id_name(String.t() | nil) :: String.t() | nil
  def personal_id_name(country) when is_binary(country), do: @personal_id_names[normalize(country)]

  def personal_id_name(_country), do: nil

  @doc """
  `personal_id_name/1`, or a generic label in the interface language.
  """
  @spec personal_id_label(String.t() | nil) :: String.t()
  def personal_id_label(country), do: personal_id_name(country) || gettext("Identification number")
end
