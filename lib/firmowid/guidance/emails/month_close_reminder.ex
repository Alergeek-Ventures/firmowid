defmodule Firmowid.Guidance.Emails.MonthCloseReminder do
  @moduledoc """
  The second email about closing the month (`Firmowid.Guidance.MonthClose`), a month after the first: what
  waits in the inbox now.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Core.MonthCloseEmail
  alias Firmowid.Guidance.MonthClose

  @impl true
  def key, do: :month_close_reminder

  @impl true
  defdelegate due?(organization, today), to: MonthClose

  # They alone see the company's books in the inbox.
  @impl true
  def audience, do: :accountant

  @impl true
  defdelegate content(context), to: MonthClose

  @impl true
  def build(recipient, content), do: MonthCloseEmail.build(recipient, :reminder, content)
end
