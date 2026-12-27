defmodule Firmowid.Invoicing.RecurringInvoice.MonthInName do
  @moduledoc """
  The month in an item's name, such as "Opieka IT, grudzień 2026", that moves with each occurrence.

  The pattern of a cycle holds `[miesiąc]` in its place, or `[poprzedni miesiąc]` for an invoice that
  bills the month before. Names on invoices are Polish, so are the months and the marks.
  """

  @months ~w(styczeń luty marzec kwiecień maj czerwiec lipiec sierpień wrzesień październik listopad grudzień)
  @this "[miesiąc]"
  @previous "[poprzedni miesiąc]"

  @doc "Replaces the month of `date`, or the one before it, with its mark."
  @spec mark(String.t(), Date.t()) :: String.t()
  def mark(name, date) do
    name
    |> String.replace(~r/#{text(date)}/iu, @this)
    |> String.replace(~r/#{text(Date.shift(date, month: -1))}/iu, @previous)
  end

  @doc "Puts the month of an occurrence on `date` in place of the marks."
  @spec fill(String.t(), Date.t()) :: String.t()
  def fill(name, date) do
    name
    |> String.replace(@this, text(date))
    |> String.replace(@previous, text(Date.shift(date, month: -1)))
  end

  defp text(date), do: "#{Enum.at(@months, date.month - 1)} #{date.year}"
end
