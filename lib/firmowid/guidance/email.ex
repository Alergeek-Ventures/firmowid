defmodule Firmowid.Guidance.Email do
  @moduledoc """
  A guidance email (`Firmowid.Guidance`): when it is due, who gets it and what they get.
  The template itself stays with the feature it is about.

  Two kinds of conditions decide what an organization gets: `due?/2` whether the email is
  due at all on a day, and `content/1` which variant fits the organization now, that the
  email does not apply to it, or that it does not apply yet.
  """

  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Scope

  @typedoc "A member who gets the email."
  @type recipient :: %{
          email: String.t(),
          first_name: String.t() | nil,
          locale: :pl | :en | :uk | nil
        }

  @typedoc """
  What `content/1` reads: the organization, its active members the email is for, the
  scope of `Firmowid.SystemActor` `:guidance_mailer` bound to the organization, and how
  many times the email already waited (`{:wait, seconds}`).
  """
  @type context :: %{
          organization: Organization.t(),
          members: [User.t()],
          scope: Scope.t(),
          waits: non_neg_integer()
        }

  @doc "The email's key, recorded on its `Firmowid.Guidance.Delivery`; never change it."
  @callback key() :: atom()

  @doc """
  Whether the email is due `today` for the organization, for the daily dispatch
  (`Firmowid.Guidance.Workers.Dispatcher`). An email without it is queued by what starts
  it, as the welcome email by the organization's creation.
  """
  @callback due?(Organization.t(), today :: Date.t()) :: boolean()

  @doc "The lowest role of the members who get the email."
  @callback audience() :: Firmowid.Core.UserRole.t()

  @doc """
  What the email says to this organization now:

  - `{:ok, content}`: a content map with the `variant` it is; with `members` it goes to
    those of the context's members only;
  - `:skip`: the email does not apply to the organization, and never will;
  - `:later`: not yet; the next email due goes instead, and this one is due again on the
    next working day;
  - `{:wait, seconds}`: look again in `seconds`, before any other email;
  - `{:error, reason}`: reading what it needs failed; the job retries.
  """
  @callback content(context()) ::
              {:ok,
               %{
                 required(:variant) => atom(),
                 optional(:members) => [User.t()],
                 optional(atom()) => term()
               }}
              | :skip
              | :later
              | {:wait, pos_integer()}
              | {:error, term()}

  @doc "Builds the email for one recipient from the content."
  @callback build(recipient(), content :: map()) :: Swoosh.Email.t()

  @optional_callbacks due?: 2
end
