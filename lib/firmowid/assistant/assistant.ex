defmodule Firmowid.Assistant do
  @moduledoc "Durable, organization-scoped assistant conversations and approval decisions."
  use Ash.Domain, extensions: [AshAi]
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Assistant.Attachment
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.Message
  alias Firmowid.Assistant.Note
  alias Firmowid.Billing.Month
  alias Firmowid.Scope

  require Ash.Query

  @question_limit_message gettext_noop(
                            "Your plan's monthly limit of questions to the assistant is used up. A higher plan has more questions."
                          )

  tools do
    tool :add_cost_invoice_from_attachment, Attachment, :add_cost_invoice do
      annotations title: "Add cost invoice from an attached file",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: true

      description "Add a cost invoice (an invoice, receipt or bill the company paid or must pay) from a file the user " <>
                    "attached to their message, by its attachment_id. Call it once for each file. Firmowid reads the " <>
                    "file in the background; wait_for_cost_invoice_files then tells what it became. When the user names " <>
                    "the transfer that paid it, pass transaction_id: the invoice is linked to that transaction when " <>
                    "they match closely. Adding the same file again does not add it twice. Reading files counts toward " <>
                    "the plan's monthly document limit."
    end
  end

  resources do
    resource Attachment do
      define :get_attachment, action: :read, get_by: [:id]
      define :add_cost_invoice_from_attachment, action: :add_cost_invoice, args: [:attachment_id]
    end

    resource Conversation do
      define :start_conversation, action: :start
      define :start_subject_conversation, action: :for_subject
      define :start_analysis_conversation, action: :for_analysis
      define :get_conversation, action: :read, get_by: [:id]
      define :list_conversations, action: :list
      define :send_message, action: :send_message
      define :respond_to_plan, action: :respond_to_plan
    end

    resource Message do
      define :list_messages, action: :list
    end

    resource Note do
      define :list_notes, action: :list
      define :forget_notes, action: :forget, args: [:ids]
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc "Returns unanswered calls from an awaiting session with its ordered messages loaded."
  @spec pending_calls(map()) :: [map()]
  def pending_calls(%{status: :awaiting_approval, messages: messages}) do
    messages
    |> Firmowid.Assistant.Transcript.pending_calls()
    |> Enum.map(&Map.take(&1, ["id", "name", "arguments"]))
  end

  def pending_calls(_conversation), do: []

  @doc """
  Starts a conversation about a subject, as `start_subject_conversation` does with `params`, and
  sends its first question. When the question is refused, for example over the plan's monthly
  limit, no conversation is left either.
  """
  @spec ask_about_subject(map(), String.t(), Scope.t()) ::
          {:ok, Conversation.t()} | {:error, term()}
  def ask_about_subject(params, question, scope),
    do: start_with_question(&start_subject_conversation(params, &1), question, scope)

  @doc "Like `ask_about_subject/3`, about an analysis view, with the `params` of `start_analysis_conversation`."
  @spec ask_about_analysis(map(), String.t(), Scope.t()) ::
          {:ok, Conversation.t()} | {:error, term()}
  def ask_about_analysis(params, question, scope),
    do: start_with_question(&start_analysis_conversation(params, &1), question, scope)

  defp start_with_question(start, question, scope) do
    opts = [scope: scope]

    Ash.transact(
      [Conversation, Message, Attachment],
      fn ->
        with {:ok, conversation} <- start.(opts),
             {:ok, conversation} <-
               send_message(
                 conversation,
                 %{text: question, expected_version: conversation.version},
                 opts
               ) do
          # `Ash.transact/3` wraps it in an ok tuple.
          conversation
        end
      end,
      tenant: scope.tenant
    )
  end

  @doc """
  Whether the assistant may reopen a conversation without the user choosing it: only
  one active on the current Polish calendar day. Older ones stay available in history.
  """
  @spec resumable?(map()) :: boolean()
  def resumable?(%{updated_at: updated_at}) do
    local_date(updated_at) == local_date(DateTime.utc_now())
  end

  @doc "Whether the user may attach cost invoice files to a message: only who may add cost invoices."
  @spec can_attach_files?(Scope.t()) :: boolean()
  def can_attach_files?(scope), do: Ash.can?({Attachment, :add_cost_invoice}, scope)

  defp local_date(datetime), do: datetime |> DateTime.shift_zone!("Europe/Warsaw") |> DateTime.to_date()

  @doc """
  The questions the organization's people asked the assistant this billing month, which the
  plan's `monthly_assistant_questions` limits: their messages, not the answers or approvals.
  `opts` carry the actor and the organization as the tenant.
  """
  @spec count_questions_this_month(keyword()) :: non_neg_integer()
  def count_questions_this_month(opts) do
    {from, to} = Month.utc_bounds(Month.current())

    # Only the organization's number is read, so everyone's questions count, not only the
    # actor's, though the actor may read only their own messages.
    Message
    |> Ash.Query.filter(role == :user and inserted_at >= ^from and inserted_at < ^to)
    |> Ash.count!(Keyword.put(opts, :authorize?, false))
  end

  @doc "The refusal of a question once the plan's questions of the month are used up."
  @spec question_limit_message() :: String.t()
  def question_limit_message, do: @question_limit_message

  @doc """
  Whether an error of `start_conversation` or `send_message` says the plan's questions of
  this month are used up.
  """
  @spec question_limit_error?(term()) :: boolean()
  def question_limit_error?(%Ash.Error.Invalid{errors: errors}), do: Enum.any?(errors, &question_limit_error?/1)

  def question_limit_error?(%{message: @question_limit_message}), do: true
  def question_limit_error?(_error), do: false

  @doc "PubSub topic carrying canonical updates and ephemeral response tokens."
  @spec topic(String.t()) :: String.t()
  def topic(id), do: "assistant:conversation:" <> id
end
