defmodule Firmowid.Assistant.InvoiceCard do
  @moduledoc """
  The assistant's `show_invoice` tool: shows the user an existing invoice as a card with its
  document. The model only names the invoice. The application loads the card with the user's
  access and the browser fetches the file itself, so neither the file nor its address reaches
  the model.
  """

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Invoicing
  alias Firmowid.Scope

  @name "show_invoice"

  @doc "The name of the tool. It changes nothing, so it needs no approval."
  @spec name() :: String.t()
  def name, do: @name

  @doc "Returns the tool with its callback, for the actor's invoices."
  @spec tool(Scope.t()) :: {ReqLLM.Tool.t(), (map(), map() -> {:ok, String.t()})}
  def tool(scope) do
    tool =
      ReqLLM.Tool.new!(
        name: @name,
        description: """
        Shows the user one existing invoice as a card in the conversation, with a preview of its
        document and its download. Use it when the user asks to see, open or download an invoice
        or its PDF. You get neither the file nor a link to it. Call it once for each invoice.
        """,
        parameter_schema: %{
          "type" => "object",
          "properties" => %{
            "kind" => %{
              "type" => "string",
              "enum" => ["sales", "cost"],
              "description" => "Whether the company issued the invoice (sales) or received it (cost)"
            },
            "id" => %{
              "type" => "string",
              "format" => "uuid",
              "description" => "The invoice's id, from a tool result"
            }
          },
          "required" => ["kind", "id"],
          "additionalProperties" => false
        },
        callback: fn _arguments -> {:error, "Not run."} end
      )

    {tool, fn arguments, _context -> {:ok, Jason.encode!(show(arguments, scope))} end}
  end

  defp show(%{"kind" => kind, "id" => id}, scope) when kind in ["sales", "cost"] and is_binary(id) do
    case read(kind, id, scope) do
      {:ok, _invoice} ->
        # The model otherwise tends to tell the user that the card is above its answer.
        %{shown: true, place: "below your reply"}

      {:error, %error{}} when error in [Forbidden, Invalid] ->
        %{error: "There is no such invoice, or the user may not see it. No card was shown."}

      {:error, error} ->
        raise Ash.Error.to_error_class(error)
    end
  end

  # Arguments outside the schema; the model reads the error and corrects itself.
  defp show(_arguments, _scope), do: %{error: "Pass kind (sales or cost) and id. No card was shown."}

  defp read("sales", id, scope), do: Invoicing.get_sales_invoice(id, scope: scope)
  defp read("cost", id, scope), do: Invoicing.get_cost_invoice(id, scope: scope)
end
