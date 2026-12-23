defmodule Firmowid.Guidance.Emails.MonthCloseIntroduction do
  @moduledoc """
  The first email about closing the month (`Firmowid.Guidance.MonthClose`): how the inbox helps to do it.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Core.MonthCloseEmail
  alias Firmowid.Guidance.MonthClose

  @impl true
  def key, do: :month_close_introduction

  @impl true
  defdelegate due?(organization, today), to: MonthClose

  # They alone see the company's books in the inbox.
  @impl true
  def audience, do: :accountant

  @impl true
  defdelegate content(context), to: MonthClose

  @impl true
  def build(recipient, content), do: MonthCloseEmail.build(recipient, :introduction, content)
end
