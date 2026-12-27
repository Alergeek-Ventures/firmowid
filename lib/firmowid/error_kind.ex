defmodule Firmowid.ErrorKind do
  @moduledoc """
  Classifies error-like values into stable, non-sensitive categories.
  """

  @doc "Returns a stable, non-sensitive category for an error-like value."
  @spec classify(term()) :: String.t()
  def classify(value), do: classify(value, 0)

  # Bound both depth and fan-out; never traverse changesets, records or messages.
  defp classify(_value, depth) when depth >= 4, do: "truncated"

  defp classify(%module{errors: [_ | _] = errors}, depth)
       when module in [Ash.Error.Invalid, Ash.Error.Unknown, Ash.Error.Forbidden, Ash.Error.Framework] do
    kinds =
      errors
      |> Enum.take(8)
      |> Enum.map(&classify(&1, depth + 1))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.join(",")

    Atom.to_string(module) <> ":" <> kinds
  end

  defp classify(%Req.TransportError{reason: reason}, _depth), do: "Elixir.Req.TransportError:" <> transport_kind(reason)

  defp classify(%Postgrex.Error{postgres: %{pg_code: code}}, _depth) when is_binary(code) do
    if Regex.match?(~r/\A[0-9A-Z]{5}\z/, code) do
      category =
        %{
          "23502" => :not_null,
          "23503" => :foreign_key,
          "23505" => :unique,
          "23514" => :check,
          "23P01" => :exclusion
        }[code]

      "Elixir.Postgrex.Error:sqlstate=" <> code <> constraint_suffix(category)
    else
      "Elixir.Postgrex.Error"
    end
  end

  defp classify(%Ecto.ConstraintError{type: type}, _depth), do: "Elixir.Ecto.ConstraintError" <> constraint_suffix(type)

  # A field is named by our schema; the error's message, vars and value may hold the user's data.
  defp classify(%Ash.Error.Changes.InvalidAttribute{field: field, private_vars: vars}, _depth),
    do: "Elixir.Ash.Error.Changes.InvalidAttribute" <> field_suffix([field]) <> constraint_suffix(vars[:constraint_type])

  defp classify(%Ash.Error.Changes.InvalidChanges{fields: fields}, _depth),
    do: "Elixir.Ash.Error.Changes.InvalidChanges" <> field_suffix(fields)

  defp classify(%Ash.Error.Changes.Required{field: field}, _depth),
    do: "Elixir.Ash.Error.Changes.Required" <> field_suffix([field])

  # Oban wraps what a worker returned, `{:error, reason}`, in its own exception.
  defp classify(%Oban.PerformError{reason: {_outcome, reason}}, depth), do: classify(reason, depth)

  # Our own exceptions that sum up several failures carry the kinds this module gave them.
  defp classify(%{__exception__: true, error_kinds: [_ | _] = kinds}, _depth), do: Enum.join(kinds, ",")

  # Ash keeps only the text of an exception it caught or of an error term an action returned: the
  # exception's module with a database error's SQLSTATE, or the term's leading atom, names it.
  defp classify(%Ash.Error.Unknown.UnknownError{error: text}, _depth) when is_binary(text) do
    detail =
      case Regex.run(~r/\A\*\* \(([A-Z][\w.]*)\)(?: ERROR ([0-9A-Z]{5}) )?/, text) do
        [_text, module] -> ":Elixir." <> module
        [_text, module, code] -> ":Elixir." <> module <> ":sqlstate=" <> code
        nil -> unknown_term(text)
      end

    "Elixir.Ash.Error.Unknown.UnknownError" <> detail
  end

  # Oban refuses a job with these messages when this release lacks its worker, or when the module
  # is not a worker. The label is constant; the job's worker is in the `oban_worker` tag.
  defp classify(%RuntimeError{message: "unknown worker: " <> _worker}, _depth), do: "oban_unknown_worker"

  defp classify(%RuntimeError{message: "module is not a worker: " <> _worker}, _depth), do: "oban_unknown_worker"

  defp classify(%{__struct__: module}, _depth) when is_atom(module), do: Atom.to_string(module)

  # An HTTP API's refusal as Swoosh adapters return it: the status and the decoded body.
  defp classify({status, %{"name" => name}}, _depth) when is_integer(status) and is_binary(name) do
    if Regex.match?(~r/\A[a-z_]{1,64}\z/, name),
      do: "http:#{status}:#{name}",
      else: "http:#{status}"
  end

  defp classify({status, _body}, _depth) when is_integer(status), do: "http:#{status}"

  # A client's refusal tagged with its source, such as `{:ceidg_http_error, 401}`: the status
  # tells a rejected credential from an outage of the other side.
  defp classify({kind, status}, _depth) when is_atom(kind) and status in 100..599,
    do: Atom.to_string(kind) <> ":#{status}"

  # A code a VAT register names its refusal with, such as `{:vies_user_error, "MS_UNAVAILABLE"}`.
  # Only upper-case words of these registers pass: elsewhere such a word can be a company's name.
  defp classify({kind, code}, _depth) when kind in [:vies_user_error, :white_list_status] and is_binary(code) do
    if Regex.match?(~r/\A[A-Z]+(_[A-Z]+)*\z/, code) and byte_size(code) <= 64,
      do: Atom.to_string(kind) <> ":" <> code,
      else: Atom.to_string(kind) <> ":binary"
  end

  defp classify({kind, nested}, depth) when is_atom(kind), do: Atom.to_string(kind) <> ":" <> classify(nested, depth + 1)

  defp classify(nil, _depth), do: "null"
  defp classify(value, _depth) when is_boolean(value), do: "boolean"
  defp classify(value, _depth) when is_atom(value), do: Atom.to_string(value)
  defp classify(value, _depth) when is_binary(value), do: "binary"
  defp classify(value, _depth) when is_list(value), do: "list"
  defp classify(value, _depth) when is_map(value), do: "map"
  # A client's refusal with its details, such as `{:unexpected_status, 503, body}` or
  # `{:no_rates_found, currency, date}`: only the tag and an HTTP status are kept.
  defp classify({kind, status, _details}, _depth) when is_atom(kind) and status in 100..599,
    do: Atom.to_string(kind) <> ":#{status}"

  defp classify({kind, _detail, _details}, _depth) when is_atom(kind), do: Atom.to_string(kind)

  defp classify(value, _depth) when is_tuple(value), do: "tuple"
  defp classify(value, _depth) when is_integer(value), do: "integer"
  defp classify(value, _depth) when is_float(value), do: "float"
  defp classify(value, _depth) when is_pid(value), do: "pid"
  defp classify(value, _depth) when is_reference(value), do: "reference"
  defp classify(value, _depth) when is_function(value), do: "function"
  defp classify(_value, _depth), do: "other"

  # Req 0.7 delegates transport reasons to Mint 1.11. TLS tuples contain
  # arbitrary peer text: classify their tag, never stringify their contents.
  defp transport_kind(reason) when reason in [:timeout, :etimedout], do: "timeout"
  defp transport_kind(reason) when reason in [:nxdomain, :eai_again], do: "dns"
  defp transport_kind(reason) when reason in [:closed, :econnreset], do: "closed"
  defp transport_kind(:econnrefused), do: "refused"
  defp transport_kind(:protocol_not_negotiated), do: "tls"
  defp transport_kind({tag, _}) when tag in [:tls_alert, :bad_alpn_protocol, :bad_cert], do: "tls"
  defp transport_kind(_reason), do: "other"

  defp unknown_term(text) do
    case Regex.run(~r/\Aunknown error: [[{]?:?([a-z_]\w*)/, text) do
      [_text, atom] -> ":" <> atom
      nil -> ""
    end
  end

  defp field_suffix(fields) do
    case for field <- List.wrap(fields), is_atom(field) and not is_nil(field), do: field do
      [] -> ""
      fields -> ":field=" <> Enum.join(fields, "+")
    end
  end

  defp constraint_suffix(type) when type in [:unique, :foreign_key, :check, :exclusion, :not_null],
    do: ":constraint=" <> Atom.to_string(type)

  defp constraint_suffix(_type), do: ""
end
