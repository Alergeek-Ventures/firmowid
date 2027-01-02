defmodule Firmowid.Guidance.News.Email do
  @moduledoc """
  The monthly news email (`Firmowid.Guidance.News`) from Stanisław, in the recipient's language:
  the biggest changes with a sentence each, the smaller ones as a list, and one button to the
  post. The layout follows the other emails of `Firmowid.Mailer.Letter`.

  It carries the headers by which mail programs show their own unsubscribe button (RFC 8058).
  """

  use Gettext, backend: Firmowid.Gettext
  use Firmowid.Mailer.Letter

  alias Firmowid.Guidance

  @doc "Builds the email about `issue` (a `Firmowid.Guidance.News.Issue`); `opt_out_url` turns the news off."
  @spec build(Guidance.Email.recipient(), module(), String.t()) :: Swoosh.Email.t()
  def build(recipient, issue, opt_out_url) do
    recipient
    |> stanislaw_email(fn lang, greeting ->
      content = issue.content()

      letter =
        Map.merge(content, %{
          lang: lang,
          greeting: greeting,
          post_url: issue.post_url(),
          opt_out_url: opt_out_url,
          more_heading: gettext("Smaller changes"),
          button_label: gettext("See what's new"),
          reason: gettext("We send this email once a month to everyone who uses Firmowid."),
          opt_out_label: gettext("Turn off news emails")
        })

      {content.subject, letter |> html() |> to_html(), plain_text(letter)}
    end)
    |> header("List-Unsubscribe", "<#{opt_out_url}>")
    |> header("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")
  end

  defp html(letter) do
    assigns = Map.merge(letter, %{home_url: url(~p"/"), help_url: url(~p"/pomoc")})

    ~H"""
    <.letter title={@greeting} preheader={@intro} lang={@lang}>
      <.paragraph>{typeset(@intro)}</.paragraph>

      <div :for={item <- @items} style="padding:28px 0 0;">
        <.heading margin="0 0 4px">{item.title}</.heading>
        <.paragraph>{typeset(item.text)}</.paragraph>
      </div>

      <div :if={@more != []} style="padding:28px 0 0;">
        <.heading margin="0 0 8px">{@more_heading}</.heading>
        <%!-- A table, as mail programs indent lists each in their own way. --%>
        <table
          role="presentation"
          width="100%"
          cellspacing="0"
          cellpadding="0"
          border="0"
          style="border-collapse:collapse;"
        >
          <tr :for={change <- @more}>
            <td
              class="text"
              width="16"
              valign="top"
              style={"width:16px; padding:0; #{paragraph_style()}"}
            >
              •
            </td>
            <td class="text" valign="top" style={"padding:0 0 4px; #{paragraph_style()}"}>
              {typeset(change)}
            </td>
          </tr>
        </table>
      </div>

      <div style="padding:36px 0 0; text-align:center;">
        <.button href={@post_url} variant={:dark}>{@button_label}&nbsp;&nbsp;→</.button>
      </div>

      <.signature />

      <:footer>
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {@reason} <.footer_link href={@opt_out_url}>{@opt_out_label}</.footer_link>
        </.footer_line>
      </:footer>
    </.letter>
    """
  end

  defp plain_text(letter) do
    items = Enum.map_join(letter.items, "\n\n", &"#{&1.title}\n#{&1.text}")
    more = Enum.map_join(letter.more, "\n", &"- #{&1}")

    """
    #{letter.greeting}

    #{letter.intro}

    #{items}
    #{if letter.more != [], do: "\n#{letter.more_heading}\n#{more}\n"}
    #{letter.button_label}: #{letter.post_url}

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl

    #{letter.reason}
    #{letter.opt_out_label}: #{letter.opt_out_url}
    """
  end
end
