defmodule FirmowidWeb.Settings.Components.AccountTab do
  @moduledoc """
  Function components for the account settings route.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.Auth.Components.ProviderButtons, only: [provider_icon: 1]
  import FirmowidWeb.DesignSystem.Components.CoreComponents, except: [button: 1]
  import FirmowidWeb.Settings.Components.Helpers, only: [settings_section: 1, detail_row: 1]

  alias Firmowid.Checks.RecentSignIn
  alias Firmowid.Core
  alias Firmowid.Core.IdentityProvider
  alias Firmowid.TimeFormatter
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Auth.Utilities.Navigation, as: AuthNavigation
  alias FirmowidWeb.Settings.Components.Helpers
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the main account overview route.
  """
  @spec account_tab(map()) :: Rendered.t()
  attr :current_user, :map, required: true
  attr :owned_organizations, :list, required: true
  attr :editing_account_name, :boolean, required: true
  attr :member_form, :map, required: true
  attr :editing_credentials, :boolean, required: true
  attr :email_form, :map, required: true
  attr :providers, :list, required: true, doc: "the offered providers"
  attr :connected_providers, :list, required: true
  attr :password_form, :map, required: true
  attr :current_password, :string, default: nil

  def account_tab(assigns) do
    ~H"""
    <div class="flex w-full flex-col">
      <div class="flex flex-col gap-14">
        <.name_section
          current_user={@current_user}
          editing_account_name={@editing_account_name}
          member_form={@member_form}
        />

        <.credentials_section
          current_user={@current_user}
          editing_credentials={@editing_credentials}
          email_form={@email_form}
          password_form={@password_form}
          current_password={@current_password}
        />

        <.google_login_section
          google_connected?={:google in @connected_providers}
          current_user={@current_user}
        />

        <.other_providers_section
          providers={@providers}
          connected_providers={@connected_providers}
          current_user={@current_user}
        />

        <.language_section />

        <.notifications_section current_user={@current_user} />

        <.account_closure_section
          current_user={@current_user}
          owned_organizations={@owned_organizations}
        />
      </div>
    </div>
    """
  end

  attr :current_user, :map, required: true
  attr :editing_account_name, :boolean, required: true
  attr :member_form, :map, required: true

  defp name_section(assigns) do
    ~H"""
    <.settings_section
      title={gettext("Personal data")}
      action={if(!@editing_account_name, do: "toggle_editing_account_name")}
      action_label={gettext("Edit personal data")}
    >
      <%= if @editing_account_name do %>
        <form phx-submit="save" class="space-y-4">
          <input type="hidden" name="user[name]" value={@member_form[:name].value || ""} />

          <div class="space-y-2 **:data-field-error:pbe-1">
            <Helpers.settings_field label={gettext("First name")} layout={:row} for="user_first_name">
              <.input
                type="text"
                name="user[first_name]"
                id="user_first_name"
                value={name_input_value(first_name(@member_form[:name].value))}
                errors={Inputs.translate_errors(@member_form.errors, :name)}
                input_class="w-full"
              />
            </Helpers.settings_field>

            <Helpers.settings_field label={gettext("Last name")} layout={:row} for="user_last_name">
              <.input
                type="text"
                name="user[last_name]"
                id="user_last_name"
                value={name_input_value(last_name(@member_form[:name].value))}
                input_class="w-full"
              />
            </Helpers.settings_field>

            <Helpers.settings_field
              label={gettext("Date of birth")}
              layout={:row}
              for="user_birthday"
            >
              <.input
                type="date"
                name="user[birthday]"
                id="user_birthday"
                value={birthday_input_value(@member_form[:birthday].value)}
                errors={Inputs.translate_errors(@member_form.errors, :birthday)}
                input_class="w-full"
              />
            </Helpers.settings_field>

            <Helpers.settings_field
              label={gettext("Sharing your date of birth")}
              layout={:row}
              for="user_birthday_visibility"
            >
              <.input
                type="select"
                name="user[birthday_visibility]"
                id="user_birthday_visibility"
                value={to_string(@member_form[:birthday_visibility].value || :not_shared)}
                options={[
                  {gettext("I do not share it"), "not_shared"},
                  {gettext("Day and month"), "day_with_month"},
                  {gettext("Full date"), "full_date"}
                ]}
                input_class="w-full"
              />
            </Helpers.settings_field>

            <Helpers.settings_display_field>
              <div class="flex items-start gap-4 rounded-lg bg-grey-50 p-4 role-body text-grey-700">
                <span class="shrink-0"><.icon name="hero-information-circle" class="size-5" /></span>
                <p>
                  {gettext(
                    "If you agree to share your date of birth, choose the appropriate option from the list."
                  )}
                </p>
              </div>
            </Helpers.settings_display_field>
          </div>

          <div class="flex w-full justify-end gap-3">
            <.button
              type="button"
              variant="ghost"
              phx-click="toggle_editing_account_name"
              size="small"
            >
              {gettext("Cancel")}
            </.button>

            <.button type="submit" variant="success" size="small">
              {gettext("Save")}
            </.button>
          </div>
        </form>
      <% else %>
        <div class="space-y-2">
          <.detail_row label={gettext("First name")}>
            {first_name(@current_user.member.name)}
          </.detail_row>
          <.detail_row label={gettext("Last name")}>
            {last_name(@current_user.member.name)}
          </.detail_row>
          <.detail_row label={gettext("Date of birth")}>
            {format_birthday(@current_user.member.birthday)}
          </.detail_row>
        </div>
      <% end %>
    </.settings_section>
    """
  end

  attr :current_user, :map, required: true
  attr :email_form, :map, required: true
  attr :password_form, :map, required: true
  attr :current_password, :string, default: nil
  attr :editing_credentials, :boolean, required: true

  defp credentials_section(assigns) do
    ~H"""
    <.settings_section
      title={gettext("Access data")}
      action={if(!@editing_credentials, do: "toggle_editing_credentials")}
      action_label={gettext("Edit access data")}
    >
      <.form
        :if={@editing_credentials}
        for={@email_form}
        id="email_form"
        phx-submit="change_email"
        class="space-y-4"
      >
        <div class="space-y-2 **:data-field-error:pbe-1">
          <Helpers.settings_display_field
            label={gettext("Changing your email:")}
            label_class="text-grey-900"
          >
          </Helpers.settings_display_field>

          <Helpers.settings_field
            label={gettext("New email address")}
            class="w-full"
            for={@email_form[:email].id}
            layout={:row}
          >
            <.input field={@email_form[:email]} type="email" required />
          </Helpers.settings_field>
          <Helpers.settings_field
            :if={@current_user.hashed_password}
            label={gettext("Your password")}
            class="w-full"
            for="email_form_current_password"
            layout={:row}
          >
            <.input
              field={@email_form[:current_password]}
              id="email_form_current_password"
              type="password"
              required
            />
          </Helpers.settings_field>
          <Helpers.settings_display_field
            label={
              gettext(
                "We will send a confirmation link to the new address. After opening it, confirm the change with the button on the displayed page"
              )
            }
            label_class="order-2 text-start px-1"
          >
          </Helpers.settings_display_field>
        </div>
        <div class="flex w-full justify-start gap-5 sm:justify-end">
          <.button type="submit" variant="success" size="small">
            {gettext("Save email address")}
          </.button>
        </div>
      </.form>

      <.form
        :if={@editing_credentials}
        for={@password_form}
        id="password_form"
        action={~p"/zaloguj?_action=password_updated"}
        method="post"
        phx-change="validate_password"
        phx-submit="update_password"
        class="space-y-4"
      >
        <div class="space-y-2 **:data-field-error:pbe-1">
          <Helpers.settings_display_field
            label={gettext("Changing your password:")}
            label_class="text-grey-900"
          >
          </Helpers.settings_display_field>
          <Helpers.settings_field
            label={gettext("Your password")}
            layout={:row}
            class="pb-6"
            for="current_password_for_password"
          >
            <.input
              type="password"
              name="current_password"
              id="current_password_for_password"
              value={@current_password}
              required
              input_class="w-full"
            />
          </Helpers.settings_field>

          <Helpers.settings_field
            label={gettext("New password")}
            layout={:row}
            for={@password_form[:password].id}
          >
            <.input
              field={@password_form[:password]}
              type="password"
              required
              input_class="w-full"
            />
          </Helpers.settings_field>

          <Helpers.settings_field
            label={gettext("Repeat password")}
            layout={:row}
            for={@password_form[:password_confirmation].id}
          >
            <.input
              field={@password_form[:password_confirmation]}
              type="password"
              required
              input_class="w-full"
            />
          </Helpers.settings_field>
          <Helpers.settings_display_field
            label={gettext("Enter the new password in both fields, then click \"save\"")}
            label_class="order-2 text-start px-1"
          >
          </Helpers.settings_display_field>
        </div>

        <div class="flex w-full justify-end gap-3">
          <.button
            type="button"
            variant="ghost"
            size="small"
            phx-click="toggle_editing_credentials"
          >
            {gettext("Cancel")}
          </.button>

          <.button
            type="submit"
            variant="success"
            size="small"
            phx-disable-with={pgettext("settings", "Saving...")}
          >
            {gettext("Save password")}
          </.button>
        </div>
      </.form>

      <div :if={!@editing_credentials} class="space-y-2">
        <.detail_row label={gettext("E-mail")}>{@current_user.email}</.detail_row>
        <.detail_row label={gettext("Password")}>****************</.detail_row>
      </div>
    </.settings_section>
    """
  end

  attr :google_connected?, :boolean, required: true
  attr :current_user, :map, required: true

  defp google_login_section(assigns) do
    ~H"""
    <.settings_section title={gettext("Log in with Google")}>
      <div class="flex flex-col gap-4">
        <Helpers.settings_display_field label={gettext("Linked account")} class="w-full">
          <%= if @google_connected? do %>
            <div class="flex items-center gap-2">
              <span>{@current_user.email}</span>
              <span class="text-moss-700">
                <.icon name="hero-check-circle-solid" class="size-5" />
              </span>
            </div>
          <% else %>
            {gettext("None")}
          <% end %>
        </Helpers.settings_display_field>

        <Helpers.settings_display_field>
          <div class="flex items-center gap-5">
            <.button
              type="button"
              variant="outline"
              size="small"
              phx-click="connect_provider"
              phx-value-provider="google"
              class="gap-2 self-start"
            >
              <.provider_icon provider={:google} />
              {if @google_connected?,
                do: gettext("Link another"),
                else: gettext("Connect with Google")}
            </.button>

            <.button
              :if={@google_connected?}
              type="button"
              variant="destructive"
              size="small"
              phx-click="disconnect_provider"
              phx-value-provider="google"
            >
              {gettext("Disconnect")}
            </.button>
          </div>
        </Helpers.settings_display_field>
      </div>
    </.settings_section>
    """
  end

  attr :providers, :list, required: true
  attr :connected_providers, :list, required: true
  attr :current_user, :map, required: true

  # The providers other than Google. They take an account with any address, so connecting one needs
  # a recent sign-in (see `Firmowid.Core.User.Changes.ConnectToSignedInAccount`).
  defp other_providers_section(assigns) do
    assigns =
      assign(assigns,
        others: assigns.providers -- [:google],
        recent_sign_in?: RecentSignIn.match?(assigns.current_user, %{}, [])
      )

    ~H"""
    <.settings_section :if={@others != []} title={gettext("Other ways to log in")}>
      <div class="flex flex-col gap-4">
        <Helpers.settings_display_field
          :for={provider <- @others}
          label={IdentityProvider.name(provider)}
          class="w-full"
        >
          <div id={"provider-#{provider}"} class="flex items-center gap-5">
            <%= if provider in @connected_providers do %>
              <span class="flex items-center gap-2">
                {gettext("Connected")}
                <span class="text-moss-700">
                  <.icon name="hero-check-circle-solid" class="size-5" />
                </span>
              </span>
              <.button
                type="button"
                variant="destructive"
                size="small"
                phx-click="disconnect_provider"
                phx-value-provider={provider}
              >
                {gettext("Disconnect")}
              </.button>
            <% else %>
              <.form
                :if={@recent_sign_in?}
                for={%{}}
                id={"connect-#{provider}"}
                action={AuthNavigation.provider_auth_path(provider, :settings)}
                method="post"
              >
                <.button type="submit" variant="outline" size="small" class="gap-2">
                  <.provider_icon provider={provider} />
                  {gettext("Connect")}
                </.button>
              </.form>
              <span :if={not @recent_sign_in?}>{gettext("None")}</span>
            <% end %>
          </div>
        </Helpers.settings_display_field>

        <Helpers.settings_display_field :if={
          not @recent_sign_in? and @others -- @connected_providers != []
        }>
          <div class="flex flex-col items-start gap-3">
            <p class="text-grey-700">
              {gettext("To protect your account, log in again before connecting another one.")}
            </p>
            <.form
              for={%{}}
              id="sign_in_again_to_connect_form"
              action={~p"/zaloguj-ponownie?#{[cel: "polaczenie"]}"}
              method="post"
            >
              <.button type="submit" variant="outline" size="small">
                {gettext("Log in again")}
              </.button>
            </.form>
          </div>
        </Helpers.settings_display_field>
      </div>
    </.settings_section>
    """
  end

  defp language_section(assigns) do
    assigns =
      assign(assigns,
        locale: Gettext.get_locale(Firmowid.Gettext),
        languages: FirmowidWeb.Infrastructure.Plugs.Locale.languages()
      )

    ~H"""
    <.settings_section title={gettext("Language")}>
      <.form for={%{}} action={~p"/jezyk"} id="locale_form">
        <Helpers.settings_display_field>
          <.segmented_control label={gettext("Language")}>
            <:option
              :for={{code, name} <- @languages}
              name="jezyk"
              value={code}
              lang={code}
              active={@locale == code}
            >
              {name}
            </:option>
          </.segmented_control>
        </Helpers.settings_display_field>
      </.form>
    </.settings_section>
    """
  end

  attr :current_user, :map, required: true

  # Saves at once, like the invoices card of the company tab. The guide emails are the user's
  # own choice; the company's payment reminders are on that card.
  defp notifications_section(assigns) do
    assigns =
      assign(assigns,
        guidance:
          to_form(%{"enabled" => assigns.current_user.guidance_emails_enabled},
            as: :guidance_emails
          )[:enabled],
        news:
          to_form(%{"enabled" => assigns.current_user.news_emails_enabled}, as: :news_emails)[
            :enabled
          ]
      )

    ~H"""
    <.settings_section title={pgettext("account settings", "Notifications and privacy")}>
      <Helpers.settings_display_field>
        <div class="flex flex-col gap-6">
          <%!-- Not replayed on reconnect: a recovered value would save again. --%>
          <form
            id="guidance-emails-form"
            phx-change="set_guidance_emails"
            phx-auto-recover="ignore"
            class="flex flex-col gap-2"
          >
            <.switch
              field={@guidance}
              label={pgettext("account settings", "Guide emails")}
              color="teal"
            />
            <p class="text-sm role-secondary">
              {pgettext(
                "account settings",
                "Tips on what else Firmowid can do for you. Applies only to you."
              )}
            </p>
          </form>
          <form
            id="news-emails-form"
            phx-change="set_news_emails"
            phx-auto-recover="ignore"
            class="flex flex-col gap-2"
          >
            <.switch field={@news} label={pgettext("account settings", "News")} color="teal" />
            <p class="text-sm role-secondary">
              {pgettext(
                "account settings",
                "An email once a month about what has changed in Firmowid. Applies only to you."
              )}
            </p>
          </form>
          <%!-- Reopens the consent banner with the current choice (see the CookieConsent hook). --%>
          <div>
            <.button type="button" variant="secondary" size="small" data-cookie-settings>
              {gettext("Cookie settings")}
            </.button>
          </div>
        </div>
      </Helpers.settings_display_field>
    </.settings_section>
    """
  end

  attr :current_user, :map, required: true
  attr :owned_organizations, :list, required: true

  defp account_closure_section(assigns) do
    # A superuser working as the user never may close the account.
    assigns = assign(assigns, can_close?: is_nil(Core.impersonator_id(assigns.current_user)))

    ~H"""
    <.settings_section :if={@can_close?} title={gettext("Closing the account")}>
      <div class="flex flex-col gap-4">
        <.detail_row label={gettext("Account name")}>{@current_user.email}</.detail_row>
        <Helpers.settings_display_field>
          <.button
            class="max-w-[200px]"
            type="button"
            variant="destructive"
            size="small"
            phx-click={show_modal("confirm_modal")}
          >
            {gettext("Close account")}
          </.button>
        </Helpers.settings_display_field>
      </div>

      <.close_account_modal current_user={@current_user} owned_organizations={@owned_organizations} />
    </.settings_section>
    """
  end

  @doc """
  The confirmation of closing the account, `confirm_modal`, which a button opens with
  `show_modal("confirm_modal")`; the page handles its `delete_account` event. A
  superuser working as the user must not be offered it (see the User destroy policy).
  """
  @spec close_account_modal(map()) :: Rendered.t()
  attr :current_user, :map, required: true
  attr :owned_organizations, :list, required: true

  def close_account_modal(assigns) do
    assigns =
      assign(assigns,
        # Only right after signing in (see the User destroy policy), so the modal otherwise
        # leads to the sign-in.
        recent_sign_in?: Ash.can?({assigns.current_user, :destroy}, assigns.current_user),
        closure_parts:
          split_bold(
            gettext("Are you sure you want to close your account? %{warning}",
              warning: "__BOLD__"
            )
          ),
        owned_parts:
          split_bold(
            gettext(
              "We will also delete the organizations you own and all their data: %{organizations}.",
              organizations: "__BOLD__"
            )
          )
      )

    ~H"""
    <.modal id="confirm_modal">
      <:header>
        <h3 class="text-lg font-semibold text-grey-900">
          {elem(@closure_parts, 0)}<b>{gettext("This cannot be undone.")}</b>{elem(
            @closure_parts,
            1
          )}
        </h3>
      </:header>

      <p class="role-body text-grey-700">
        {gettext(
          "We will delete your account. Employee records in companies you do not own stay with those companies."
        )}
        <%= if @owned_organizations != [] do %>
          {elem(@owned_parts, 0)}<b>{Enum.map_join(@owned_organizations, ", ", & &1.display_name)}</b>{elem(
            @owned_parts,
            1
          )}
        <% end %>
      </p>

      <p :if={not @recent_sign_in?} class="mt-3 role-body text-grey-700">
        {gettext(
          "To protect your account, log in again before closing it. After logging in you will come back here."
        )}
      </p>

      <div class="mt-6 flex w-full flex-col-reverse gap-3 sm:flex-row sm:justify-end">
        <.button type="button" variant="tertiary" phx-click={hide_modal("confirm_modal")}>
          {gettext("Cancel")}
        </.button>

        <.button
          :if={@recent_sign_in?}
          type="button"
          variant="destructive"
          phx-click="delete_account"
          phx-disable-with={gettext("Deleting...")}
        >
          {gettext("Close account")}
        </.button>

        <.form
          :if={not @recent_sign_in?}
          for={%{}}
          id="sign_in_again_form"
          action={~p"/zaloguj-ponownie"}
          method="post"
        >
          <.button type="submit" variant="destructive" class="w-full">
            {gettext("Log in again")}
          </.button>
        </.form>
      </div>
    </.modal>
    """
  end

  defp split_bold(text), do: List.to_tuple(String.split(text, "__BOLD__", parts: 2))

  defp first_name(nil), do: "—"

  defp first_name(name) do
    name
    |> to_string()
    |> String.split(~r/\s+/, trim: true)
    |> List.first()
    |> default_dash()
  end

  defp last_name(nil), do: "—"

  defp last_name(name) do
    parts = String.split(to_string(name), ~r/\s+/, trim: true)

    case parts do
      [_single] -> "—"
      [_first | rest] -> Enum.join(rest, " ")
      _ -> "—"
    end
  end

  # The dash marks a missing part in the read-only view; inputs start empty instead.
  defp name_input_value("—"), do: ""
  defp name_input_value(value), do: value

  defp default_dash(nil), do: "—"
  defp default_dash(""), do: "—"
  defp default_dash(value), do: value

  defp birthday_input_value(nil), do: ""
  defp birthday_input_value(%Date{} = date), do: Date.to_iso8601(date)
  defp birthday_input_value(date) when is_binary(date), do: date

  defp format_birthday(nil), do: "—"
  defp format_birthday(""), do: "—"

  defp format_birthday(%Date{} = date) do
    TimeFormatter.format_date(date)
  end

  defp format_birthday(date) when is_binary(date) do
    TimeFormatter.format_date(date)
  end
end
