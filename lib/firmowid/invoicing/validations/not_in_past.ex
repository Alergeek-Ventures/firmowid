defmodule Firmowid.Invoicing.Validations.NotInPast do
  @moduledoc "Refuses a date before today in Poland."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.LocalDate

  @impl true
  def validate(changeset, opts, _context) do
    if Date.before?(Ash.Changeset.get_attribute(changeset, opts[:field]), LocalDate.today()),
      do: {:error, field: opts[:field], message: gettext_noop("The date cannot be in the past.")},
      else: :ok
  end
end
