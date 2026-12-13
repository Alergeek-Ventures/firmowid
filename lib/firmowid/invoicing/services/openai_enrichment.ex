defmodule Firmowid.Invoicing.Services.OpenAIEnrichment do
  @moduledoc """
  Generates short descriptions for cost invoices using OpenAI,
  based on seller name, its display name and activity, and line items.
  """

  defmodule EmptyAnswerError do
    @moduledoc "OpenAI answered a cost invoice description request without text."
    defexception message: "OpenAI returned an empty cost invoice description"
  end

  @doc "Returns the generated description, or the error of the request or of an empty answer."
  @spec generate_description(map()) :: {:ok, String.t()} | {:error, Exception.t()}
  def generate_description(document) do
    model = ReqLLM.model!(%{provider: :openai, id: "gpt-6-luna"})

    messages = [
      ReqLLM.Context.system(
        "Jesteś asystentem dla osób zajmujących się dokumentami " <>
          "i transakcjami w przedsiębiorstwie. Pomagasz w opisywaniu " <>
          "katalogowaniu i dopasowaniu ich do siebie."
      ),
      ReqLLM.Context.user(user_prompt(document))
    ]

    {:ok, provider_module} = ReqLLM.provider(model.provider)

    {:ok, request} =
      provider_module.prepare_request(
        :chat,
        model,
        messages,
        openai_options()
      )

    case Req.request(request, request_options()) do
      {:ok, response} -> description(ReqLLM.Response.text(response.body))
      {:error, _error} = error -> error
    end
  rescue
    # Preparing the request raises too, e.g. without an API key; the caller decides how to fail.
    error -> {:error, error}
  end

  defp description(text) do
    case String.trim(text || "") do
      "" -> {:error, %EmptyAnswerError{}}
      description -> {:ok, description}
    end
  end

  defp request_options do
    :firmowid
    |> Application.get_env(:openai_enrichment, [])
    |> Keyword.get(:request_options, [])
  end

  defp openai_base_url do
    :firmowid
    |> Application.get_env(:openai_enrichment, [])
    |> Keyword.get(:base_url)
  end

  defp openai_options do
    maybe_put_base_url(
      api_key: Application.get_env(:firmowid, :openai_api_key),
      max_completion_tokens: 1200,
      reasoning_effort: :low,
      # Nothing is kept on OpenAI's side beyond its abuse-monitoring logs.
      provider_options: [store: false]
    )
  end

  defp maybe_put_base_url(options) do
    case openai_base_url() do
      base_url when is_binary(base_url) and base_url != "" ->
        Keyword.put(options, :base_url, base_url)

      _ ->
        options
    end
  end

  defp user_prompt(document) do
    String.trim("""
    Oto metadane faktury sprzedażowej, którą chcą skatalogować:
    {
      sprzedawca: #{document["seller"]},
      nazwa wyświetlana sprzedawcy (np. marka sieci franczyzowej): #{document["seller_display_name"]},
      czym zajmuje się sprzedawca: #{document["seller_activity"]},
      przedmioty na fakturze: #{inspect(document["items_list"])}
    }
    Na podstawie tych danych, przygotuj opis faktury (w języku polskim)
    Będzie on wykorzystywany przez osoby, które potencjalnie nie mają
    informacji o tym, czym zajmuje się firma sprzedawcy, lub czym jest
    dany artykuł wypisany w dokumencie.  Nie używaj słów 'faktura za'
    (bo każdy dokument to faktura) oraz nie zawieraj w opisie
    informacji, które są już dostępne w metadanych. Skup się na tym,
    co zostało zakupione, i zachowaj z pozycji ważne szczegóły (daty,
    okres, ilość, miejsce). Niejasne pozycje (kody, skróty) objaśnij na
    podstawie tego, czym zajmuje się sprzedawca. Bez pozycji napisz tylko
    ogólnie, jakiego rodzaju to zakup, bez zgadywania szczegółów.
    Dobre przykłady opisów:
    - Paliwo do samochodu z nr rej. RZ941AY, zakupione w Krakowie na stacji Orlen.
    - Abonament telekomunikacyjny, trzy numery telefonu oraz internet mobilny
    - Komunikator, opłata za jedno miejsce na planie pro start
    - Abonament na hosting email, plan Zoho Marketplace Mail Lite
    Postaraj się zamknąć w 5-10 słowach.
    """)
  end
end
