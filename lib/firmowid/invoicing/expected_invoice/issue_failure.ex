defmodule Firmowid.Invoicing.ExpectedInvoice.IssueFailure do
  @moduledoc """
  Why an invoice could not be issued automatically, saved on its forecast.

  The messages stay in English with their variables, as a validation returns them, so each person
  reads them in their own language.
  """

  @type message :: {String.t(), keyword()}

  @doc "The messages of an error, or a general one when it has none, ready to be saved."
  @spec dump(Exception.t()) :: [map()]
  def dump(error) do
    messages =
      for %{message: message} = error <- Ash.Error.to_error_class(error).errors,
          is_binary(message) and message != "",
          do: %{"message" => message, "vars" => dump_vars(Map.get(error, :vars) || [])}

    if messages == [],
      do: [%{"message" => "Something went wrong. Try again.", "vars" => %{}}],
      else: messages
  end

  defp dump_vars(vars) do
    for {key, value} <- vars, into: %{} do
      {to_string(key), if(is_integer(value) or is_binary(value), do: value, else: inspect(value))}
    end
  end

  @doc "The saved messages, as Gettext takes them."
  @spec load([map()] | nil) :: [message()]
  def load(nil), do: []

  def load(messages) do
    for %{"message" => message, "vars" => vars} <- messages,
        do: {message, Enum.map(vars, fn {key, value} -> {String.to_existing_atom(key), value} end)}
  end
end
