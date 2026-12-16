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
    Mailer.deliver_in_languages([user], fn lang, addresses ->
      action_email(addresses, url, confirmation_copy(email_change?, hd(addresses)), lang)
    end)
  end

  @doc """
  Deliver password reset instructions to the given user.
  """
  @spec deliver_reset_password_instructions(user :: map(), url :: String.t()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_reset_password_instructions(user, url) do
    Mailer.deliver_in_languages([user], fn lang, addresses ->
      action_email(addresses, url, reset_password_copy(hd(addresses)), lang)
    end)
  end

  @doc """
  Deliver a sign-in code, with a link that fills it in, to the given address, in the
  given locale's language (Polish when `nil`, e.g. when there is no account yet).
  """
  @spec deliver_sign_in_code(
          email :: String.t(),
          code :: String.t(),
          url :: String.t(),
          locale :: :pl | :en | :uk | nil
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_sign_in_code(email, code, url, locale) do
    Mailer.deliver_in_languages([%{email: email, locale: locale}], fn lang, addresses ->
      sign_in_code_email(addresses, code, url, lang)
    end)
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

  defp action_email(addresses, url, copy, lang) do
    assigns = %{
      title: copy.title,
      intro: copy.intro,
      action_label: copy.action,
      notice: copy.notice,
      email: hd(addresses),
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
    |> to(addresses)
    |> Mailer.from_notifications()
    |> subject(copy.title)
    |> text_body(text)
    |> html_body(html)
  end

  defp sign_in_code_email(addresses, code, url, lang) do
    email = hd(addresses)

    assigns = %{
      title: gettext("Sign-in code"),
      intro: gettext("Your Firmowid sign-in code for %{email}:", email: email),
      ask: gettext("Enter it on the sign-in page or use the button below. The code is valid for 15 minutes."),
      action_label: gettext("Log in"),
      notice: gettext("If you did not request a code, ignore this email."),
      email: email,
      code: code,
      url: url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    html =
      to_html(~H"""
      <.letter title={@title} preheader={"#{@title}: #{@code}"} lang={@lang}>
        <.paragraph><.emphasized text={@intro} value={@email} /></.paragraph>
        <p
          class="ink"
          style={"margin:16px 0; font-family:Menlo,Consolas,monospace; font-size:28px; line-height:36px; font-weight:600; letter-spacing:6px; color:#{ink()};"}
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

    #{assigns.intro} #{code}

    #{assigns.ask}

    #{assigns.action_label}: #{url}

    #{assigns.notice}
    """

    new()
    |> to(addresses)
    |> Mailer.from_notifications()
    |> subject(assigns.title)
    |> text_body(text)
    |> html_body(html)
  end
end
