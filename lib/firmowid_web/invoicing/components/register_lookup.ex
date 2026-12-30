defmodule FirmowidWeb.Invoicing.Components.RegisterLookup do
  @moduledoc """
  What KRS, CEIDG and GUS answered to a lookup by NIP (`NipApiClient`), shown under the
  NIP field of a counterparty's form.

  The form keeps the lookup as `%{nip: nip, organization: nil | organization}`, without
  the organization while the registers are being asked.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Inputs, only: [error_slot: 1]

  alias Firmowid.Core.Nip
  alias Phoenix.HTML.FormField
  alias Phoenix.LiveView.Rendered

  @type lookup :: %{nip: String.t(), organization: map() | nil}

  attr :id, :string, required: true
  attr :field, FormField, required: true, doc: "the NIP field"
  attr :lookup, :map, required: true, doc: "the lookup, nil before the first one"

  attr :hint, :boolean,
    default: true,
    doc: "false when the registers do not know the number, a foreign one"

  attr :note, :string, default: nil, doc: "what else to know before typing, after the hint"

  attr :class, :any,
    default: "min-h-6 pbs-1",
    doc: "the room kept, enough for the longest state, and the 4px above the error"

  @doc """
  Renders the NIP field's error, that the registers are being asked, each one's answer or
  a hint, all in the same room, so that a lookup does not move the rest of the form. Render
  the field with `show_error={false}`.
  """
  @spec register_lookup(map()) :: Rendered.t()
  def register_lookup(assigns) do
    ~H"""
    <div id={@id} role="status">
      <.error_slot field={@field} class={@class}>
        <p
          :if={is_nil(@lookup) and @hint}
          class="mbs-1 text-xs role-secondary in-data-invoice-screen:leading-5"
        >
          {gettext("Fetch the data from KRS, CEIDG and GUS by NIP.")} {@note}
        </p>
        <p
          :if={loading?(@lookup)}
          class="mbs-1 text-xs text-grey-700 in-data-invoice-screen:leading-5"
        >
          {gettext("Fetching from KRS, CEIDG and GUS...")}
        </p>
        <ul
          :if={@lookup && @lookup.organization}
          class="mbs-1 flex flex-wrap gap-x-3 text-xs text-grey-700 in-data-invoice-screen:leading-5"
        >
          <li
            :for={{register, name} <- [krs: "KRS", ceidg: "CEIDG", gus: "GUS"]}
            class="flex items-center gap-1"
          >
            <.answer name={name} answer={@lookup.organization.registers[register]} />
          </li>
        </ul>
      </.error_slot>
    </div>
    """
  end

  attr :lookup, :map, required: true, doc: "the lookup, nil before the first one"
  attr :rest, :global, doc: "`phx-click` with the event that starts the lookup"

  @doc """
  Renders the button that starts the lookup, a square as tall as the NIP field beside it.
  While the registers are being asked it is disabled and shows a spinner.
  """
  @spec lookup_button(map()) :: Rendered.t()
  def lookup_button(assigns) do
    ~H"""
    <.icon_button
      label={gettext("Fetch data")}
      variant="tertiary"
      class="size-8.5!"
      disabled={loading?(@lookup)}
      aria-busy={to_string(loading?(@lookup))}
      {@rest}
    >
      <Lucideicons.loader_circle
        :if={loading?(@lookup)}
        class="motion-safe:animate-spin"
        aria-hidden="true"
      />
      <Lucideicons.cloud_download :if={not loading?(@lookup)} aria-hidden="true" />
    </.icon_button>
    """
  end

  attr :name, :string, required: true
  attr :answer, :atom, required: true

  defp answer(%{answer: :found} = assigns) do
    ~H"""
    <Lucideicons.check class="size-3.5 shrink-0 text-teal-700" aria-hidden="true" />
    <span aria-hidden="true">{@name}</span>
    <span class="sr-only">{gettext("%{register}: fetched", register: @name)}</span>
    """
  end

  defp answer(%{answer: :absent} = assigns) do
    ~H"""
    <Lucideicons.minus class="size-3.5 shrink-0 text-grey-500" aria-hidden="true" />
    {gettext("%{register}: no entry", register: @name)}
    """
  end

  defp answer(%{answer: :unavailable} = assigns) do
    ~H"""
    <Lucideicons.triangle_alert class="size-3.5 shrink-0 text-rust-700" aria-hidden="true" />
    {gettext("%{register}: no answer", register: @name)}
    """
  end

  @doc "Whether the registers are still being asked."
  @spec loading?(lookup() | nil) :: boolean()
  def loading?(lookup), do: match?(%{organization: nil}, lookup)

  @doc "Whether the lookup is about the NIP now in the form."
  @spec for_nip?(lookup() | nil, String.t() | nil) :: boolean()
  def for_nip?(%{nip: nip}, typed) when is_binary(typed), do: nip == Nip.normalize_digits(typed)
  def for_nip?(_lookup, _typed), do: false

  @doc """
  Whether to start a lookup without a click: a complete NIP was typed and the registers were
  not asked about it yet.
  """
  @spec due?(lookup() | nil, String.t() | nil) :: boolean()
  def due?(lookup, typed), do: Nip.valid?(typed) and not for_nip?(lookup, typed)

  @doc "The message under the NIP field for a lookup that failed."
  @spec error_message(term()) :: String.t()
  def error_message(:invalid_nip), do: gettext("must be a valid NIP number")
  def error_message(:not_found), do: gettext("No counterparty found for the given NIP")
  def error_message(_reason), do: gettext("Could not fetch the counterparty data")
end
