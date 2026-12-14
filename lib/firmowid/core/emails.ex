defmodule Firmowid.Core.Emails do
  @moduledoc """
  Transactional email delivery for authentication flows.

  Sends confirmation, password reset, and email change instructions and sign-in codes
  via Swoosh. Called by `AshAuthentication.Sender` implementations.
  """

  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [to_html: 1]
  import Swoosh.Email

  alias Firmowid.Mailer
  alias Firmowid.Mailer.Letter

  @doc """
  Deliver account confirmation instructions to the given user.
  """
  @spec deliver_confirmation_instructions(
          user :: map(),
          url :: String.t(),
          email_change? :: boolean()
        ) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_confirmation_instructions(user, url, email_change? \\ false) do
    copy =
      if email_change? do
        %{
          title: "Potwierdź nowy adres email",
          lead: "Zmieniasz adres email konta w Firmowidzie na ",
          ask: "Potwierdź, że to Twój adres, a zapiszemy zmianę.",
          action: "Potwierdź adres email",
          notice: "Jeśli to nie Ty zmieniasz adres, zignoruj tę wiadomość."
        }
      else
        %{
          title: "Potwierdź adres email",
          lead: "Zakładasz konto w Firmowidzie na adres ",
          ask: "Potwierdź, że to Twój adres, a dokończymy rejestrację.",
          action: "Potwierdź adres email",
          notice: "Jeśli to nie Ty zakładasz konto, zignoruj tę wiadomość."
        }
      end

    deliver_action_email(to_string(user.email), url, copy)
  end

  @doc """
  Deliver password reset instructions to the given user.
  """
  @spec deliver_reset_password_instructions(user :: map(), url :: String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_reset_password_instructions(user, url) do
    deliver_action_email(to_string(user.email), url, %{
      title: "Ustaw nowe hasło",
      lead: "Ktoś poprosił o nowe hasło do konta w Firmowidzie na adres ",
      ask: "Jeśli to Ty, ustaw je przyciskiem poniżej.",
      action: "Ustaw nowe hasło",
      notice: "Jeśli to nie Ty prosisz o nowe hasło, zignoruj tę wiadomość. Obecne hasło nadal działa."
    })
  end

  @doc """
  Deliver a sign-in code, with a link that fills it in, to the given address.
  """
  @spec deliver_sign_in_code(email :: String.t(), code :: String.t(), url :: String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_sign_in_code(email, code, url) do
    title = "Kod do logowania"
    lead = "Kod do logowania w Firmowidzie na adres "

    ask =
      "Wpisz go na stronie logowania albo zaloguj się przyciskiem poniżej. Kod jest ważny 15 minut."

    notice = "Jeśli to nie Ty prosisz o kod, zignoruj tę wiadomość."

    assigns = %{
      email: email,
      code: code,
      url: url,
      title: title,
      lead: lead,
      ask: ask,
      notice: notice,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    html =
      to_html(~H"""
      <Letter.letter title={@title} preheader={"#{@title}: #{@code}"}>
        <Letter.paragraph>
          {Letter.typeset(@lead)}
          <span class="ink" style={"font-weight:600; color:#{Letter.ink()};"}>{@email}</span>:
        </Letter.paragraph>
        <p
          class="ink"
          style={"margin:16px 0; font-family:Menlo,Consolas,monospace; font-size:28px; line-height:36px; font-weight:600; letter-spacing:6px; color:#{Letter.ink()};"}
        >
          {@code}
        </p>
        <Letter.paragraph>{Letter.typeset(@ask)}</Letter.paragraph>
        <%!-- font-size:0 drops the line box an inline button table would leave under itself. --%>
        <div style="padding-top:32px; font-size:0; line-height:0;">
          <Letter.button href={@url}>Zaloguj się</Letter.button>
        </div>
        <:footer>
          <Letter.company_line home_url={@home_url} help_url={@help_url} />
          <Letter.footer_line margin_bottom={0}>{Letter.typeset(@notice)}</Letter.footer_line>
        </:footer>
      </Letter.letter>
      """)

    text = """
    #{title}

    #{lead}#{email}: #{code}

    #{ask}

    Zaloguj się: #{url}

    #{notice}
    """

    deliver(email, title, text, html)
  end

  # One sentence naming the account's address, one button and a "not you?" notice; the
  # layout of the "Potwierdzenie adresu email" and "Nowe hasło" frames in Figma.
  defp deliver_action_email(email, url, copy) do
    assigns = %{
      email: email,
      url: url,
      copy: copy,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    html =
      to_html(~H"""
      <Letter.letter title={@copy.title} preheader={@copy.title}>
        <Letter.paragraph>
          {Letter.typeset(@copy.lead)}
          <span class="ink" style={"font-weight:600; color:#{Letter.ink()};"}>{@email}</span>. {Letter.typeset(
            @copy.ask
          )}
        </Letter.paragraph>
        <%!-- font-size:0 drops the line box an inline button table would leave under itself. --%>
        <div style="padding-top:32px; font-size:0; line-height:0;">
          <Letter.button href={@url}>{@copy.action}</Letter.button>
        </div>
        <:footer>
          <Letter.footer_line>
            Jeśli przycisk nie działa, otwórz
            <Letter.footer_link href={@url}>{@url}</Letter.footer_link>
          </Letter.footer_line>
          <Letter.company_line home_url={@home_url} help_url={@help_url} />
          <Letter.footer_line margin_bottom={0}>{Letter.typeset(@copy.notice)}</Letter.footer_line>
        </:footer>
      </Letter.letter>
      """)

    text = """
    #{copy.title}

    #{copy.lead}#{email}. #{copy.ask}

    #{copy.action}: #{url}

    #{copy.notice}
    """

    deliver(email, copy.title, text, html)
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp deliver(recipient, subject, text_body, html_body) do
    email =
      new()
      |> to(recipient)
      |> Mailer.from_notifications()
      |> subject(subject)
      |> text_body(text_body)
      |> html_body(html_body)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end
end
