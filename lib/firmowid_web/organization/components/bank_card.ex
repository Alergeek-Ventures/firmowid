defmodule FirmowidWeb.Organization.Components.BankCard do
  @moduledoc """
  The miniature payment card that stands for a bank in the bank picker.

  Each card is the bank's brand colour with its logo inside, as drawn in Figma:
  36 by 24 pixels, 2px radius. A bank the design does not name gets a neutral
  white card with the logo GoCardless serves for it.

  The card only decorates the tile; the bank's name next to it carries the
  meaning, so the card is hidden from assistive technology.
  """

  use FirmowidWeb, :html

  # The card background and the logo inside it, per bank. The background is the
  # bank's own brand colour, taken from Figma, not from the Firmowid palette.
  # Millennium's logo is the whole card, so it carries its own background.
  @cards %{
    pko: {"bg-[#13488e] px-[10px] py-1", "h-[15px] w-auto"},
    mbank: {"bg-[#26221e]", "h-6 w-auto"},
    ing: {"bg-[#ff6200]", "w-5"},
    santander: {"bg-[#ec0000]", "w-4"},
    pekao: {"bg-[#d71a20]", "size-5"},
    millennium: {"", "size-full"},
    alior: {"bg-[#6b113d]", "size-4"},
    bnp: {"bg-[#019d67]", "size-4"}
  }

  # How GoCardless names each bank in the Polish list; the word boundary
  # keeps "ING" from matching a longer word that merely contains it.
  @banks [
    {~r/pko/, :pko},
    {~r/mbank/, :mbank},
    {~r/\bing\b/, :ing},
    {~r/santander/, :santander},
    {~r/pekao/, :pekao},
    {~r/millennium/, :millennium},
    {~r/alior/, :alior},
    {~r/paribas/, :bnp}
  ]

  @doc """
  Renders the card for the bank `name`; a bank without a card in the design
  falls back to its logo from GoCardless, fetched by `institution_id`.
  """
  @spec bank_card(map()) :: Phoenix.LiveView.Rendered.t()
  attr :name, :string, required: true
  attr :institution_id, :string, required: true

  def bank_card(assigns) do
    bank = bank(assigns.name)

    assigns =
      assigns
      |> assign(:card_class, card_class(bank))
      |> assign(:logo_class, logo_class(bank))
      |> assign(:src, src(bank, assigns.institution_id))

    ~H"""
    <span
      class={[
        "flex h-6 w-9 shrink-0 items-center justify-center overflow-hidden rounded-[2px]",
        @card_class
      ]}
      aria-hidden="true"
    >
      <img src={@src} alt="" class={@logo_class} />
    </span>
    """
  end

  defp card_class(:neutral), do: "border border-grey-200 bg-white p-1"
  defp card_class(bank), do: elem(@cards[bank], 0)

  defp logo_class(:neutral), do: "h-4 w-auto max-w-full object-contain"
  defp logo_class(bank), do: elem(@cards[bank], 1)

  # The logo files are the marks drawn in Figma, one per bank.
  defp src(:pko, _institution_id), do: ~p"/images/banks/bank-pko.svg"
  defp src(:mbank, _institution_id), do: ~p"/images/banks/bank-mbank.svg"
  defp src(:ing, _institution_id), do: ~p"/images/banks/bank-ing.svg"
  defp src(:santander, _institution_id), do: ~p"/images/banks/bank-santander.svg"
  defp src(:pekao, _institution_id), do: ~p"/images/banks/bank-pekao.png"
  defp src(:millennium, _institution_id), do: ~p"/images/banks/bank-millennium.svg"
  defp src(:alior, _institution_id), do: ~p"/images/banks/bank-alior.svg"
  defp src(:bnp, _institution_id), do: ~p"/images/banks/bank-bnp-paribas.svg"

  defp src(:neutral, institution_id), do: ~p"/banki/#{institution_id}/logotyp"

  defp bank(name) do
    name = String.downcase(name)

    Enum.find_value(@banks, :neutral, fn {pattern, bank} ->
      if Regex.match?(pattern, name), do: bank
    end)
  end
end
