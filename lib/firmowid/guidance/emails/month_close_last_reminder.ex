defmodule Firmowid.Guidance.Emails.MonthCloseLastReminder do
  @moduledoc """
  The last email about closing the month (`Firmowid.Guidance.MonthClose`), a month after the second: what
  is left, and the rhythm to keep without the emails.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Core.MonthCloseEmail
  alias Firmowid.Guidance.MonthClose

  @impl true
  def key, do: :month_close_last_reminder

  @impl true
  defdelegate due?(organization, today), to: MonthClose

  # They alone see the company's books in the inbox.
  @impl true
  def audience, do: :accountant

  @impl true
  defdelegate content(context), to: MonthClose

  @impl true
  def build(recipient, content), do: MonthCloseEmail.build(recipient, :last_reminder, content)
end
