defmodule FirmowidWeb.Analysis.Utilities.Industry do
  @moduledoc """
  Labels of the industries an organization chooses its analysis template from.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Analysis.IndustryTemplate

  @doc "Select options of the supported industries."
  @spec options() :: [{String.t(), IndustryTemplate.industry()}]
  def options, do: Enum.map(IndustryTemplate.industries(), &{label(&1), &1})

  @doc "Names the industry."
  @spec label(IndustryTemplate.industry()) :: String.t()
  def label(:services), do: gettext("Services")
  def label(:gastronomy), do: gettext("Food service")
  def label(:retail), do: gettext("Retail")

  @doc "Names the Lucide icon of the industry."
  @spec icon(IndustryTemplate.industry()) :: String.t()
  def icon(:services), do: "folder-kanban"
  def icon(:gastronomy), do: "cake"
  def icon(:retail), do: "grid-2x2"

  @doc "Says how Firmowid reads the finances of the industry, from its income channels and key costs."
  @spec description(IndustryTemplate.industry()) :: String.t()
  def description(:services), do: gettext("We keep an eye on the cost of people, subcontractors and software.")

  def description(:gastronomy), do: gettext("We split income into the dining room, delivery and catering.")

  def description(:retail), do: gettext("We split income into the shop and online sales.")
end
