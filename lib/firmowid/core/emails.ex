defmodule Firmowid.Core.Emails do
  @moduledoc """
  Transactional email delivery for authentication flows.

  Sends confirmation, password reset, and email change instructions and sign-in codes
  via Swoosh, each in the recipient's language (Polish when they chose none).
  Called by `AshAuthentication.Sender` implementations.
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Mailer

  @doc """
  Deliver account confirmation instructions to the given user.
  """
  @spec deliver_confirmation_instructions(
          user :: map(),
          url :: String.t(),
          email_change? :: boolean()
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_confirmation_instructions(user, url, email_change? \\ false) do
    Mailer.deliver_to_each([user], fn lang, address ->
      action_email(address, url, confirmation_copy(email_change?, address), lang)
    end)
  end

  @doc """
  Deliver password reset instructions to the given user.
  """
  @spec deliver_reset_password_instructions(user :: map(), url :: String.t()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_reset_password_instructions(user, url) do
    Mailer.deliver_to_each([user], fn lang, address ->
      action_email(address, url, reset_password_copy(address), lang)
    end)
  end

  @doc """
  Deliver a sign-in code to the given address, in the given locale's language (Polish when
  `nil`, e.g. when there is no account yet).

    * `:new_account?` - the address has no account yet, so the email asks to confirm it.
    * `:code_screen` - where the button leads: the sign-up's screen of the code (`:sign_up`) or the
      login's (`:log_in`). The link carries neither the code nor the address, so it signs nobody in;
      a browser that does not know the address asks for it.
  """
  @spec deliver_sign_in_code(
          email :: String.t(),
          code :: String.t(),
          locale :: :pl | :en | :uk | nil,
          opts :: [new_account?: boolean(), code_screen: :sign_up | :log_in]
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_sign_in_code(email, code, locale, opts) do
    new_account? = Keyword.fetch!(opts, :new_account?)
    url = code_screen_url(Keyword.fetch!(opts, :code_screen))

    Mailer.deliver_to_each([%{email: email, locale: locale}], fn lang, address ->
      sign_in_code_email(address, code, url, sign_in_code_copy(new_account?), lang)
    end)
  end

  defp code_screen_url(:sign_up), do: url(~p"/rejestracja/kod")
  defp code_screen_url(:log_in), do: url(~p"/zaloguj-kodem")

  defp sign_in_code_copy(true) do
    %{
      title: gettext("Verify your email address"),
      notice: gettext("If you did not create an account, ignore this email.")
    }
  end

  defp sign_in_code_copy(false) do
    %{
      title: gettext("Sign-in code"),
      notice: gettext("If you did not request a code, ignore this email.")
    }
  end

  # The copy is built inside the builder, so its gettext calls run in the recipient's
  # language. One sentence naming the account's address, one button and a "not you?"
  # notice; the layout of the "Potwierdzenie adresu email" and "Nowe hasło" frames in Figma.
  defp confirmation_copy(true, email) do
    %{
      title: gettext("Confirm your new email address"),
      intro:
        gettext(
          "You are changing the email address of your Firmowid account to %{email}. Confirm that it is your address and we will save the change.",
          email: email
        ),
      action: gettext("Confirm your email address"),
      notice: gettext("If you did not request this change, ignore this email.")
    }
  end

  defp confirmation_copy(false, email) do
    %{
      title: gettext("Confirm your email address"),
      intro:
        gettext(
          "You are creating a Firmowid account with the email address %{email}. Confirm that it is your address and we will finish your registration.",
          email: email
        ),
      action: gettext("Confirm your email address"),
      notice: gettext("If you did not create an account, ignore this email.")
    }
  end

  defp reset_password_copy(email) do
    %{
      title: gettext("Set a new password"),
      intro:
        gettext(
          "Someone requested a new password for the Firmowid account with the email address %{email}. If it was you, set it using the button below.",
          email: email
        ),
      action: gettext("Set a new password"),
      notice: gettext("If you did not request a new password, ignore this email. Your current password still works.")
    }
  end

  defp action_email(address, url, copy, lang) do
    assigns = %{
      title: copy.title,
      intro: copy.intro,
      action_label: copy.action,
      notice: copy.notice,
      email: address,
      url: url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    html =
      to_html(~H"""
      <.letter title={@title} preheader={@title} lang={@lang}>
        <.paragraph><.emphasized text={@intro} value={@email} /></.paragraph>
        <.action href={@url}>{@action_label}</.action>
        <:footer>
          <.fallback_line href={@url} lang={@lang} />
          <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
          <.footer_line margin_bottom={0}>{typeset(@notice)}</.footer_line>
        </:footer>
      </.letter>
      """)

    text = """
    #{copy.title}

    #{copy.intro}

    #{copy.action}: #{url}

    #{copy.notice}
    """

    new()
    |> to(address)
    |> Mailer.from_notifications()
    |> subject(copy.title)
    |> text_body(text)
    |> html_body(html)
  end

  # The "Potwierdzenie adresu email" frame in Figma. The code is spaced by the styles alone, so
  # that it copies as six letters; Figma has no dark frame, so there it takes the dark band's rust.
  defp sign_in_code_email(email, code, url, copy, lang) do
    assigns = %{
      title: copy.title,
      intro: gettext("The code to sign in to Firmowid for %{email}.", email: email),
      ask: gettext("Type it on the sign-in page."),
      action_label: gettext("Continue to Firmowid"),
      notice: copy.notice,
      email: email,
      code: code,
      url: url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    html =
      to_html(~H"""
      <.letter
        title={@title}
        preheader={"#{@title}: #{@code}"}
        lang={@lang}
        css="@media (prefers-color-scheme: dark) { .code { color: #D2936D !important; } }"
      >
        <.paragraph><.emphasized text={@intro} value={@email} /></.paragraph>
        <p
          class="code"
          style={"margin:8px 0; -webkit-user-select:all; user-select:all; font-family:#{font()}; font-size:27px; line-height:32px; font-weight:600; letter-spacing:6.5px; color:#{accent()};"}
        >
          {@code}
        </p>
        <.paragraph>{typeset(@ask)}</.paragraph>
        <.action href={@url}>{@action_label}</.action>
        <:footer>
          <.fallback_line href={@url} lang={@lang} />
          <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
          <.footer_line margin_bottom={0}>{typeset(@notice)}</.footer_line>
        </:footer>
      </.letter>
      """)

    text = """
    #{assigns.title}

    #{assigns.intro}

    #{code}

    #{assigns.ask}

    #{assigns.action_label}: #{url}

    #{assigns.notice}
    """

    new()
    |> to(email)
    |> Mailer.from_notifications()
    |> subject(assigns.title)
    |> text_body(text)
    |> html_body(html)
  end
end
