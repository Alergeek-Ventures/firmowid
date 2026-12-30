defmodule FirmowidUI.Invoicing.Issuance do
  @moduledoc """
  User-confirmed issuance of a previewed invoice or correction, with the asynchronous KSeF
  lifecycle, or outside KSeF when the law allows it (`Firmowid.Ksef.Obligation`), and of a pro
  forma, which has nothing to do with KSeF. The MCP
  confirmation widget and the assistant's invoice card hold one of these and render it with
  `FirmowidUI.Invoicing.Components.Issuance`; each interface supplies its own scope, action
  context and shell.

  `confirmation_id` becomes the issued document's ID, so confirming the same preview twice, or
  reopening it after issuance, finds the issued document instead of issuing another one.
  """
  use Gettext, backend: Firmowid.Gettext

  alias AshPhoenix.FormData.Error
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Preview
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Obligation
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Scope
  alias FirmowidUI.Components.Inputs

  @invoice_loads [
    :buyer_id_type,
    :is_paid_on_issue,
    :is_paid_advance_correction,
    :payment_date,
    :corrected_invoice,
    :net_value,
    :vat_value,
    :gross_value,
    :amount,
    reference_invoice:
      {%{},
       [
         :amount,
         :net_value,
         :vat_value,
         :gross_value,
         :buyer_id_type,
         sales_invoice_items: [:net_value, :vat_value, :gross_value]
       ]},
    sales_invoice_items: [:net_value, :vat_value, :gross_value]
  ]

  @enforce_keys [:kind, :arguments, :confirmation_id, :context]
  defstruct [
    :kind,
    :arguments,
    :confirmation_id,
    :context,
    invoice: nil,
    issued_id: nil,
    phase: :review,
    connection: nil,
    invoice_number: "",
    invoice_warnings: [],
    next_numbers: [],
    errors: [],
    submission_info: nil,
    # Whether the user may choose to issue the document outside KSeF.
    outside_ksef_allowed?: false,
    show_vat: true,
    # Whether the preview carries Firmowid's logo and link, as the issued invoice will.
    firmowid_branding: true,
    # The invoice note and comment typed during review, kept apart from the loaded invoice so a
    # reload, also after one that failed, shows them again.
    edited_notes: nil
  ]

  @type kind :: :invoice | :correction | :pro_forma
  @type t :: %__MODULE__{}

  @doc """
  Starts a confirmation for the arguments of a `preview_sales_invoice` (`:invoice`),
  `preview_sales_invoice_correction` (`:correction`) or `preview_pro_forma` (`:pro_forma`)
  call. `context` is the action context both the preview and the issuance run with.
  """
  @spec new(kind(), map(), String.t() | nil, map()) :: t()
  def new(kind, arguments, confirmation_id, context) when kind in [:invoice, :correction, :pro_forma] do
    %__MODULE__{
      kind: kind,
      arguments: arguments,
      confirmation_id: confirmation_id,
      context: context
    }
  end

  @doc "Loads the review, or the issued document when this confirmation was already used."
  @spec load(t(), Scope.t()) :: t()
  def load(issuance, scope) do
    with {:ok, connection} <- connection(issuance, scope),
         {:ok, organization} <- Core.get_organization(scope.tenant, scope: scope),
         {:ok, existing} <- existing_confirmation(issuance, scope) do
      issuance = %{
        issuance
        | connection: connection,
          show_vat: organization.is_vat_payer,
          firmowid_branding: Invoicing.firmowid_branding?(organization),
          errors: []
      }

      case existing do
        nil -> load_preview(issuance, scope)
        :withdrawn -> withdrawn(issuance)
        invoice -> display_issued(issuance, invoice)
      end
    else
      {:error, _reason} ->
        %{
          issuance
          | invoice: nil,
            errors: [gettext("Unable to load the invoice preview. Try again.")]
        }
    end
  end

  defp connection(%{kind: :pro_forma}, _scope), do: {:ok, nil}
  defp connection(_issuance, scope), do: Ksef.connection_status(scope: scope)

  @doc "Selects the number typed or picked during review."
  @spec select_number(t(), String.t(), Scope.t()) :: t()
  def select_number(%{phase: :review, invoice: invoice} = issuance, number, scope) when not is_nil(invoice) do
    number = String.trim(number)

    %{
      issuance
      | invoice_number: number,
        invoice_warnings: number_warnings(issuance, number, scope),
        invoice: %{invoice | invoice_number: number},
        errors: []
    }
  end

  def select_number(issuance, _number, _scope), do: issuance

  @doc "Keeps the note printed on the invoice and the internal comment edited during review."
  @spec update_notes(t(), String.t(), String.t()) :: t()
  def update_notes(%{phase: :review, invoice: invoice} = issuance, note, comment) when not is_nil(invoice) do
    %{
      issuance
      | invoice: %{invoice | invoice_note: note, internal_note: comment},
        edited_notes: %{invoice_note: note, internal_note: comment}
    }
  end

  def update_notes(issuance, _note, _comment), do: issuance

  @doc """
  Issues the reviewed document when its data still matches the preview the user saw: in KSeF, or
  outside it with `outside_ksef?: true`.
  """
  @spec confirm(t(), Scope.t(), keyword()) :: t()
  def confirm(issuance, scope, opts \\ [])

  def confirm(%{phase: :review, invoice: invoice} = issuance, scope, opts) when not is_nil(invoice) do
    outside_ksef? = Keyword.get(opts, :outside_ksef?, false)

    with {:ok, connection} <- issuing_connection(issuance, scope, outside_ksef?),
         {:ok, _result, current} <- preview(issuance, scope) do
      issuance = %{issuance | connection: connection}
      # The number and notes are edited in the widget, independently of the saved draft.
      current =
        Map.merge(current, Map.take(invoice, [:invoice_number, :invoice_note, :internal_note]))

      if Preview.review_snapshot(current) == Preview.review_snapshot(invoice) do
        issue(issuance, outside_ksef?, scope)
      else
        issuance
        |> load_preview(scope)
        |> Map.put(:errors, [
          if(issuance.kind == :pro_forma,
            do: gettext("The pro forma data changed. Review the updated preview and confirm again."),
            else: gettext("The invoice data changed. Review the updated preview and confirm again.")
          )
        ])
      end
    else
      {:not_connected, connection} ->
        %{
          issuance
          | connection: connection,
            errors: [gettext("Connect KSeF before issuing the invoice.")]
        }

      {:error, error} ->
        %{issuance | errors: error_messages(issuance, error)}
    end
  end

  def confirm(issuance, _scope, _opts), do: issuance

  defp issuing_connection(%{kind: :pro_forma}, _scope, _outside_ksef?), do: {:ok, nil}

  defp issuing_connection(_issuance, scope, outside_ksef?) do
    with {:ok, connection} <- Ksef.connection_status(scope: scope) do
      if outside_ksef? or connection.status == :connected,
        do: {:ok, connection},
        else: {:not_connected, connection}
    end
  end

  @doc "Reloads the review, or the KSeF status of the issued document."
  @spec refresh(t(), Scope.t()) :: t()
  def refresh(%{issued_id: nil} = issuance, scope), do: load(issuance, scope)
  def refresh(issuance, scope), do: refresh_issued(issuance, scope)

  @doc "Applies a `{:ksef_invoice_status, _}` broadcast about the issued document."
  @spec ksef_status(t(), map(), Scope.t()) :: t()
  def ksef_status(%{issued_id: id} = issuance, %{invoice_id: id, status: :failed}, scope) when not is_nil(id) do
    # The submission worker has already withdrawn a document KSeF did not accept, unless it was
    # issued offline: that one keeps its number. Its job may still look running at this moment.
    case refresh_issued(issuance, scope) do
      %{phase: phase} = refreshed when phase in [:deleted, :returned_to_draft] -> refreshed
      %{invoice: nil} = refreshed -> refreshed
      %{phase: :submitted} = refreshed -> refreshed
      refreshed -> %{refreshed | phase: :failed}
    end
  end

  def ksef_status(%{issued_id: id} = issuance, %{invoice_id: id}, scope) when not is_nil(id),
    do: refresh_issued(issuance, scope)

  def ksef_status(issuance, _status, _scope), do: issuance

  @doc "Drops loaded document data when the interface's authorization ends."
  @spec clear(t()) :: t()
  def clear(issuance), do: %{issuance | invoice: nil, connection: nil, errors: [], submission_info: nil}

  @doc """
  Whether the user can issue the document now: under review, numbered and, unless it is a pro forma,
  connected to KSeF.
  """
  @spec confirmable?(t()) :: boolean()
  def confirmable?(%{kind: :pro_forma} = issuance), do: reviewed?(issuance)

  def confirmable?(issuance), do: reviewed?(issuance) and match?(%{status: :connected}, issuance.connection)

  @doc "Whether the user can issue the document outside KSeF now, which needs no KSeF connection."
  @spec confirmable_outside_ksef?(t()) :: boolean()
  def confirmable_outside_ksef?(issuance),
    do: reviewed?(issuance) and not is_nil(issuance.connection) and issuance.outside_ksef_allowed?

  @doc "The fact about the buyer that lets the document be issued outside KSeF, which the user confirms."
  @spec private_purpose(String.t()) :: String.t()
  def private_purpose(buyer), do: gettext("%{buyer} buys for their own use, not for a business.", buyer: buyer)

  @doc "What the user agrees to by issuing the document outside KSeF."
  @spec outside_ksef_notice(:invoice | :correction) :: String.t()
  def outside_ksef_notice(:correction),
    do:
      gettext(
        "The correction will be issued without being sent to KSeF. Its data cannot be edited afterwards. Changes will require another correction."
      )

  def outside_ksef_notice(:invoice),
    do:
      gettext(
        "The invoice will be issued without being sent to KSeF. Its data cannot be edited afterwards. Changes will require a correction invoice."
      )

  defp reviewed?(issuance) do
    issuance.phase == :review and not is_nil(issuance.invoice) and issuance.invoice_number != ""
  end

  @doc "Names the document's state in the widget heading."
  @spec heading(t()) :: String.t()
  def heading(%{phase: :review, kind: :correction}), do: gettext("Confirm invoice correction")
  def heading(%{phase: :review, kind: :pro_forma}), do: gettext("Confirm pro forma")
  def heading(%{phase: :review}), do: gettext("Confirm invoice")
  def heading(%{phase: :submitting}), do: gettext("The invoice is being sent")
  def heading(%{phase: :submitted}), do: gettext("Invoice sent to KSeF")
  def heading(%{phase: :outside_ksef}), do: gettext("Invoice issued")
  def heading(%{phase: :pro_forma}), do: gettext("Pro forma issued")
  def heading(_issuance), do: gettext("KSeF submission failed")

  @doc "Explains the document's state after confirmation."
  @spec status_message(atom()) :: String.t()
  def status_message(:submitting), do: gettext("The invoice is saved. Sending to KSeF…")
  def status_message(:submitted), do: gettext("KSeF accepted the invoice.")
  def status_message(:outside_ksef), do: gettext("Issued outside KSeF")

  def status_message(:pro_forma),
    do: gettext("This is a pro forma — it does not go to KSeF and does not count as a sale.")

  def status_message(:failed), do: gettext("The invoice is saved, but KSeF submission failed.")

  def status_message(:not_submitted), do: gettext("The invoice is saved, but KSeF submission has not started.")

  def status_message(:returned_to_draft),
    do:
      gettext(
        "KSeF did not accept the invoice, so it returned to a draft without a number. Correct its details and issue it again."
      )

  def status_message(:deleted),
    do: gettext("The correction could not be sent and was removed. Prepare a new correction after fixing its details.")

  defp existing_confirmation(%{kind: :pro_forma} = issuance, scope) do
    with {:ok, %ProFormaInvoice{} = pro_forma} <-
           Invoicing.get_pro_forma(issuance.confirmation_id,
             scope: scope,
             not_found_error?: false
           ),
         do: {:ok, Document.from_pro_forma(pro_forma)}
  end

  defp existing_confirmation(issuance, scope) do
    id = action_arguments(issuance)["invoice_id"] || issuance.confirmation_id

    case Invoicing.get_sales_invoice(id,
           scope: scope,
           load: @invoice_loads,
           not_found_error?: false
         ) do
      {:ok, %{invoice_number: number} = invoice} when not is_nil(number) -> {:ok, invoice}
      {:ok, _draft_or_missing} -> previous_attempt(issuance)
      {:error, reason} -> {:error, reason}
    end
  end

  defp previous_attempt(issuance) do
    # A withdrawn document keeps the record of its submission, also a deleted correction.
    # Reopening the same confirmation must not issue it a second time.
    info = SubmissionInfo.for_invoice(%{id: issuance.confirmation_id})
    {:ok, if(SubmissionInfo.attempted?(info), do: :withdrawn)}
  end

  defp load_preview(issuance, scope) do
    with {:ok, _result, invoice} <- preview(issuance, scope),
         {:ok, next_number, next_numbers} <- next_numbers(issuance, invoice, scope),
         {:ok, outside_ksef_allowed?} <- outside_ksef_allowed?(issuance, invoice, scope) do
      number = invoice.invoice_number || next_number

      select_number(
        %{
          issuance
          | invoice: Map.merge(invoice, issuance.edited_notes || %{}),
            outside_ksef_allowed?: outside_ksef_allowed?,
            invoice_number: number,
            next_numbers: next_numbers,
            phase: :review,
            errors: []
        },
        number,
        scope
      )
    else
      {:error, error} ->
        %{issuance | invoice: nil, errors: error_messages(issuance, error)}
    end
  end

  # The number to propose and the ones to choose from.
  defp next_numbers(%{kind: :pro_forma}, invoice, scope) do
    {:ok, Invoicing.next_pro_forma_number(invoice.issue_date, scope: scope),
     Invoicing.get_next_pro_forma_numbers_for_series(invoice.issue_date, scope: scope)}
  end

  defp next_numbers(issuance, invoice, scope) do
    draft_id = action_arguments(issuance)["invoice_id"]

    with {:ok, next_number} <-
           SalesInvoice.get_next_number(
             invoice.issue_date,
             series(issuance),
             draft_id,
             %{buyer_type: invoice.buyer_type},
             scope: scope
           ) do
      {:ok, next_number,
       Invoicing.get_next_numbers_for_series(invoice.issue_date, [scope: scope],
         omit_invoice_id: draft_id,
         buyer_type: invoice.buyer_type
       )}
    end
  end

  # A pro forma never goes to KSeF, so there is no choice to offer.
  defp outside_ksef_allowed?(%{kind: :pro_forma}, _invoice, _scope), do: {:ok, false}

  defp outside_ksef_allowed?(issuance, invoice, scope) do
    with {:ok, obligation} <- obligation(issuance, invoice, scope),
         do: {:ok, Obligation.outside_ksef_allowed?(obligation)}
  end

  defp obligation(%{kind: :invoice}, invoice, _scope), do: {:ok, Obligation.of_invoice(invoice)}

  defp obligation(issuance, correction, scope) do
    with {:ok, original} <-
           Invoicing.get_sales_invoice(action_arguments(issuance)["original_invoice_id"],
             scope: scope,
             load: [:third_parties, :corrections]
           ) do
      {:ok, Obligation.of_correction(original, correction)}
    end
  end

  # Runs the same authorized AshAi preview tool the model called, so the document matches the
  # one the model prepared, including the tool's loads.
  defp preview(issuance, %{actor: actor, tenant: tenant}) do
    name =
      case issuance.kind do
        :invoice -> :preview_sales_invoice
        :correction -> :preview_sales_invoice_correction
        :pro_forma -> :preview_pro_forma
      end

    [otp_app: :firmowid, tools: [name], actor: actor, tenant: tenant]
    |> AshAi.exposed_tools()
    |> Enum.find(&(&1.name == name))
    |> case do
      nil ->
        {:error, :forbidden}

      tool ->
        AshAi.Tools.execute(
          tool,
          issuance.arguments,
          %{actor: actor, tenant: tenant, context: issuance.context},
          encode?: false
        )
    end
  end

  defp series(%{kind: :correction}), do: "FK"
  defp series(_issuance), do: nil

  defp number_warnings(_issuance, "", _scope), do: []

  defp number_warnings(%{kind: :pro_forma} = issuance, number, scope),
    do: Invoicing.pro_forma_number_warnings(number, issuance.invoice.issue_date, scope: scope)

  defp number_warnings(issuance, number, scope) do
    SalesInvoice.validate_number!(
      number,
      issuance.invoice.issue_date,
      action_arguments(issuance)["invoice_id"],
      %{buyer_type: issuance.invoice.buyer_type},
      scope: scope
    )
  end

  defp issue(issuance, outside_ksef?, scope) do
    case issue_document(issuance, outside_ksef?, scope) do
      {:ok, invoice} -> refresh_issued(%{issuance | issued_id: invoice.id}, scope)
      {:error, error} -> recover_confirmation(issuance, error, scope)
    end
  end

  defp issue_document(%{kind: :invoice} = issuance, outside_ksef?, scope) do
    context = Map.put_new(issuance.context, :analytics_source, :assistant)

    case action_arguments(issuance)["invoice_id"] do
      nil ->
        Invoicing.issue_sales_invoice(
          %{
            input: confirmed_input(issuance),
            confirmation_id: issuance.confirmation_id,
            outside_ksef: outside_ksef?
          },
          scope: scope,
          context: context
        )

      draft_id ->
        with {:ok, draft} <- Invoicing.get_sales_invoice(draft_id, scope: scope) do
          Invoicing.finalize_sales_invoice_draft(
            draft,
            %{input: confirmed_input(issuance), outside_ksef: outside_ksef?},
            scope: scope,
            private_arguments: %{expected_review: Preview.review_snapshot(issuance.invoice)},
            context: context
          )
        end
    end
  end

  defp issue_document(%{kind: :correction} = issuance, outside_ksef?, scope) do
    Invoicing.correct_sales_invoice(
      %{
        input: confirmed_input(issuance),
        original_invoice_id: action_arguments(issuance)["original_invoice_id"],
        confirmation_id: issuance.confirmation_id,
        outside_ksef: outside_ksef?
      },
      scope: scope,
      context: issuance.context
    )
  end

  defp issue_document(%{kind: :pro_forma} = issuance, _outside_ksef?, scope) do
    pro_forma =
      Map.merge(action_arguments(issuance)["pro_forma"] || %{}, %{
        "number" => issuance.invoice_number,
        "invoice_note" => issuance.invoice.invoice_note,
        "internal_note" => issuance.invoice.internal_note
      })

    Invoicing.issue_pro_forma_from_input(%{pro_forma: pro_forma},
      scope: scope,
      private_arguments: %{confirmation_id: issuance.confirmation_id},
      context: issuance.context
    )
  end

  defp confirmed_input(issuance) do
    attrs = action_arguments(issuance)["invoice"] || %{}

    attrs
    |> Map.put("invoice_number", issuance.invoice_number)
    |> Map.put("issue_date", Date.to_iso8601(issuance.invoice.issue_date))
    |> Map.put("invoice_note", issuance.invoice.invoice_note)
    |> Map.put("internal_note", issuance.invoice.internal_note)
  end

  defp recover_confirmation(issuance, error, scope) do
    case existing_confirmation(issuance, scope) do
      {:ok, %{invoice_number: number} = invoice} when not is_nil(number) ->
        display_issued(issuance, invoice)

      {:ok, :withdrawn} ->
        withdrawn(issuance)

      _ ->
        operation = if issuance.kind == :correction, do: :correct, else: :issue
        FailureReporter.report_unexpected(error, operation, scope.tenant)
        %{issuance | errors: error_messages(issuance, error)}
    end
  end

  defp action_arguments(issuance), do: issuance.arguments["input"] || %{}

  # A pro forma deleted since then goes back to its review: nothing of it is left, and it may be
  # issued again.
  defp refresh_issued(%{kind: :pro_forma} = issuance, scope) do
    case existing_confirmation(issuance, scope) do
      {:ok, nil} ->
        load(%{issuance | issued_id: nil, phase: :review}, scope)

      {:ok, document} ->
        display_issued(issuance, document)

      {:error, _reason} ->
        %{issuance | errors: [gettext("Unable to load the invoice preview. Try again.")]}
    end
  end

  defp refresh_issued(issuance, scope) do
    case Invoicing.get_sales_invoice(issuance.issued_id,
           scope: scope,
           load: @invoice_loads,
           not_found_error?: false
         ) do
      {:ok, %{invoice_number: number} = invoice} when not is_nil(number) ->
        display_issued(issuance, invoice)

      {:ok, _draft_or_missing} ->
        withdrawn(issuance)

      {:error, _reason} ->
        %{issuance | errors: [gettext("Unable to refresh the invoice status. Try again.")]}
    end
  end

  defp display_issued(%{kind: :pro_forma} = issuance, document) do
    %{issuance | invoice: document, issued_id: document.id, phase: :pro_forma, errors: []}
  end

  defp display_issued(issuance, invoice) do
    info = SubmissionInfo.for_invoice(invoice)

    %{
      issuance
      | invoice: invoice,
        issued_id: invoice.id,
        phase: if(invoice.ksef_exemption, do: :outside_ksef, else: info.status),
        submission_info: info,
        errors: []
    }
  end

  # KSeF rejection removes a correction and returns an invoice to an unnumbered draft.
  defp withdrawn(issuance) do
    phase = if issuance.kind == :correction, do: :deleted, else: :returned_to_draft
    %{issuance | invoice: nil, phase: phase, errors: []}
  end

  defp error_messages(issuance, %{errors: errors}) do
    errors
    |> Enum.flat_map(&form_errors/1)
    |> case do
      [] when issuance.kind == :pro_forma ->
        [gettext("Unable to issue the pro forma. Check its details and try again.")]

      [] ->
        [gettext("Unable to issue the invoice. Check its details and try again.")]

      messages ->
        messages
    end
  end

  defp error_messages(issuance, error), do: error_messages(issuance, Ash.Error.to_error_class(error))

  defp form_errors(error) do
    if Error.impl_for(error) do
      error
      |> Error.to_form_error()
      |> List.wrap()
      |> Enum.map(fn {_field, message, bindings} ->
        Inputs.translate_error({message, bindings})
      end)
    else
      []
    end
  end
end
