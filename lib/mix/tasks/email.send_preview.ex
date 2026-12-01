defmodule Mix.Tasks.Email.SendPreview do
  @shortdoc "Sends a real email template through Resend to one test address"
  @moduledoc """
  Sends an email built by the application's own code through Resend, so it can be
  checked in real email clients (Apple Mail, Gmail, phone apps).

      mix email.send_preview --list
      mix email.send_preview confirmation --to you@example.com
      mix email.send_preview all --to you@example.com

  Every recipient (to, cc, bcc) is replaced with `--to`, so a template that addresses
  admins or customers never reaches them. The Resend key is read from
  `RESEND_API_KEY` (Infisical dev `/app`). Links and fonts point to `--asset-host`
  (default https://firmowid.pl), because clients cannot load localhost. Email images
  are attached inline from priv/static instead, so images not deployed yet still show.

  Add new templates to `previews/0`.
  """

  use Mix.Task

  alias Firmowid.Core.Emails
  alias Firmowid.Core.WelcomeEmail
  alias Firmowid.Mailer
  alias FirmowidWeb.Core.Endpoint

  @default_asset_host "https://firmowid.pl"
  @sample_url "https://firmowid.pl/podglad-maila"

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(args) do
    {options, names} =
      OptionParser.parse!(args, strict: [to: :string, list: :boolean, asset_host: :string])

    if options[:list] do
      Enum.each(previews(), fn {name, _fun} -> Mix.shell().info(name) end)
    else
      send_previews(names, options)
    end

    :ok
  end

  # Each preview calls the real delivery function with sample data.
  defp previews do
    [
      {"confirmation", fn to -> Emails.deliver_confirmation_instructions(%{email: to}, @sample_url) end},
      {"email_change", fn to -> Emails.deliver_confirmation_instructions(%{email: to}, @sample_url, true) end},
      {"reset_password", fn to -> Emails.deliver_reset_password_instructions(%{email: to}, @sample_url) end},
      {"welcome_both_pending", welcome(:pending, :pending, true)},
      {"welcome_ksef_connected", welcome(:connected, :pending, false)},
      {"welcome_bank_connected", welcome(:pending, :connected, false)},
      {"welcome_both_connected", welcome(:connected, :connected, false)},
      {"ksef_digest", &ksef_digest/1}
    ]
  end

  # The three invoices from the Figma design; OVHcloud has a possible transfer.
  defp ksef_digest(to) do
    invoices = [
      sample_invoice("OVHcloud", "FV/2026/12/04812", ~D[2026-12-15], "492.00", [
        "SYS-GAME-1 AMD Ryzen 5 3600X",
        "Backup 500 GB",
        "IPv4",
        "Licencja"
      ]),
      sample_invoice("VanityStyle", "12/2026/VS", ~D[2026-12-10], "1074.00", [
        "Program Karta FitProfit: pracownik × 5, osoba towarzysząca × 1"
      ]),
      sample_invoice("Kalafiornia", "K/118/12/2026", ~D[2026-12-14], "1476.00", [
        "Usługi w ramach biura coworkingowego"
      ])
    ]

    summaries = %{
      hd(invoices).id => %{top_suggestions: [%{score: 0.9, booking_date_label: "wczoraj"}]}
    }

    with {:ok, _email} <-
           Firmowid.Invoicing.Digests.Email.deliver_ksef_invoice_digest(%{email: to}, invoices,
             invoice_summaries: summaries
           ),
         do: {:ok, nil}
  end

  defp sample_invoice(seller, identifier, due_date, amount, items) do
    %{
      id: Ecto.UUID.generate(),
      seller_display_name: seller,
      seller: seller,
      invoice_identifier: identifier,
      due_date: due_date,
      amount: Money.new!("PLN", amount),
      items_list: Enum.map(items, &%{name: &1})
    }
  end

  defp welcome(ksef, bank, first_steps?) do
    fn to ->
      %{email: to, first_name: "Anna"}
      |> WelcomeEmail.build(%{ksef: ksef, bank: bank, first_steps?: first_steps?})
      |> Mailer.deliver()
    end
  end

  defp send_previews(names, options) do
    to = options[:to] || Mix.raise("Pass the recipient with --to")
    selected = select(names)

    Mix.Task.run("app.config")
    # Invoice amounts are formatted with ex_money, which needs its locale data loaded.
    {:ok, _apps} = Application.ensure_all_started(:ex_money)
    configure_resend!(to)
    start_endpoint!(options[:asset_host] || @default_asset_host)

    Enum.each(selected, fn {name, fun} ->
      case fun.(to) do
        {:ok, _email} -> Mix.shell().info("Sent #{name} to #{to}")
        {:error, reason} -> Mix.shell().error("Failed #{name}: #{inspect(reason)}")
      end
    end)
  end

  defp select(["all"]), do: previews()
  defp select([]), do: Mix.raise("Name a preview, `all`, or use --list")

  defp select(names) do
    known = Map.new(previews())

    Enum.map(names, fn name ->
      {name, Map.get(known, name) || Mix.raise("Unknown preview #{name}, see --list")}
    end)
  end

  defp configure_resend!(to) do
    api_key = System.get_env("RESEND_API_KEY")

    if api_key in [nil, ""], do: Mix.raise("RESEND_API_KEY is not set (Infisical dev /app)")

    {:ok, _apps} = Application.ensure_all_started(:req)
    Application.put_env(:swoosh, :api_client, Swoosh.ApiClient.Req)

    Application.put_env(:firmowid, Mailer,
      adapter: __MODULE__.RedirectAdapter,
      api_key: api_key,
      redirect_to: to
    )
  end

  # Phoenix.VerifiedRoutes.static_url/2 reads the URL of a running endpoint.
  defp start_endpoint!(asset_host) do
    %URI{scheme: scheme, host: host, port: port} = URI.parse(asset_host)
    config = Application.get_env(:firmowid, Endpoint, [])

    Application.put_env(
      :firmowid,
      Endpoint,
      Keyword.merge(config, server: false, url: [scheme: scheme, host: host, port: port])
    )

    {:ok, _apps} = Application.ensure_all_started(:phoenix)
    {:ok, _pid} = Endpoint.start_link()
  end

  defmodule RedirectAdapter do
    @moduledoc false
    # Sends through Resend after replacing every recipient with the test address and
    # attaching the email images inline.

    use Swoosh.Adapter, required_config: [:api_key, :redirect_to]

    @image_url ~r{https?://[^"]+/images/email/([\w.-]+\.png)}

    @impl Swoosh.Adapter
    def deliver(email, config) do
      to = Keyword.fetch!(config, :redirect_to)

      email
      |> Map.merge(%{to: [{"", to}], cc: [], bcc: []})
      |> inline_images()
      |> Swoosh.Adapters.Resend.deliver(config)
    end

    defp inline_images(%{html_body: html} = email) do
      names =
        @image_url |> Regex.scan(html, capture: :all_but_first) |> List.flatten() |> Enum.uniq()

      attachments =
        Enum.map(names, fn name ->
          Swoosh.Attachment.new(
            Application.app_dir(:firmowid, "priv/static/images/email/#{name}"),
            filename: name,
            content_type: "image/png",
            type: :inline,
            cid: name
          )
        end)

      %{
        email
        | html_body: Regex.replace(@image_url, html, "cid:\\1"),
          attachments: email.attachments ++ attachments
      }
    end
  end
end
