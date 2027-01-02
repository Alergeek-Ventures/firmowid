# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.Bytecraft do
  @moduledoc """
  Seeds for the primary organization: Biuro Cyfrowe.
  Creates users, org, counterparties, projects, bank accounts, and a mock blob.
  """

  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Core.Organization, as: CoreOrganization
  alias Firmowid.Core.User, as: CoreUser
  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.CredentialMetadata
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Repo
  alias Firmowid.Seeds.Helpers
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.ProjectUser

  require Ash.Query

  @roles %{
    kira: :admin,
    tomek: :accountant,
    sable: :employee,
    jules: :invoicing,
    maren: :employee,
    wiki: :sales_invoicing
  }

  @profiles %{
    kira: %{
      name: "Kinga Nowak",
      phone: "+48 501 200 300",
      slack_url: "https://example.slack.com/team/U_KIRA_001",
      bank_account_number: "PL17 1050 0002 0000 4444 5555 6666",
      birthday: ~D[1991-11-07],
      correspondence_address: "ul. Marszałkowska 11/4, 00-624 Warszawa",
      residence_address: "ul. Marszałkowska 11/4, 00-624 Warszawa"
    },
    tomek: %{
      name: "Tomasz Wiśniewski",
      phone: "+48 502 300 400",
      slack_url: "https://example.slack.com/team/U_TOMEK_002",
      bank_account_number: "PL27 1140 2004 0000 3002 0135 5387",
      birthday: ~D[1994-04-22],
      birthday_visibility: :day_with_month,
      correspondence_address: "ul. Świdnicka 36/8, 50-068 Wrocław",
      residence_address: "ul. Świdnicka 36/8, 50-068 Wrocław"
    },
    sable: %{
      name: "Sabina Kowalczyk",
      phone: "+48 503 400 500",
      slack_url: "https://example.slack.com/team/U_SABLE_003",
      birthday: ~D[1996-08-14],
      correspondence_address: "ul. Floriańska 22/10, 31-021 Kraków",
      residence_address: "ul. Floriańska 22/10, 31-021 Kraków"
    },
    jules: %{
      name: "Julia Wójcik",
      phone: "+48 504 500 600",
      slack_url: "https://example.slack.com/team/U_JULES_004",
      # Soon, so that the calendar in the inbox has a birthday to show.
      birthday: Date.utc_today() |> Date.add(17) |> Date.shift(year: -37),
      birthday_visibility: :day_with_month,
      correspondence_address: "ul. Piotrkowska 80/15, 90-265 Łódź",
      residence_address: "ul. Piotrkowska 80/15, 90-265 Łódź"
    },
    maren: %{
      name: "Marek Lewandowski",
      phone: "+48 505 600 700",
      slack_url: "https://example.slack.com/team/U_MAREN_005",
      birthday: ~D[1997-02-28],
      correspondence_address: "ul. Długa 45/2, 80-831 Gdańsk",
      residence_address: "ul. Długa 45/2, 80-831 Gdańsk"
    },
    wiki: %{
      name: "Wiktoria Zielińska",
      phone: "+48 506 700 800",
      slack_url: "https://example.slack.com/team/U_WIKI_006",
      birthday: ~D[1993-06-19],
      birthday_visibility: :full_date,
      correspondence_address: "ul. Półwiejska 12/3, 61-888 Poznań",
      residence_address: "ul. Półwiejska 12/3, 61-888 Poznań"
    }
  }

  @seed_actor %CoreUser{
    id: "00000000-0000-0000-0000-000000000000",
    member: %Firmowid.Core.Member{role: :admin}
  }

  def seed! do
    users = seed_users()
    bytecraft = seed_organization(users.kira)

    Helpers.seed_tax_year!(bytecraft.id, %{
      vat_period: :monthly,
      cit_rate: :reduced,
      cit_advances: :quarterly
    })

    users = seed_org_membership(bytecraft, users)
    counterparties = seed_counterparties(bytecraft)
    projects = seed_projects(bytecraft, users, counterparties)
    blob = seed_blob(bytecraft)
    seed_ksef_credential(bytecraft)
    bank_accounts = seed_bank_accounts(bytecraft)

    %{
      users: users,
      bytecraft: bytecraft,
      counterparties: counterparties,
      projects: projects,
      blob: blob,
      bank_accounts: bank_accounts
    }
  end

  # ===========================================================================
  # Users — Biuro Cyfrowe team
  # ===========================================================================

  defp seed_users do
    register = fn email ->
      Ash.Seed.upsert!(
        CoreUser,
        %{email: email, hashed_password: Argon2.hash_pwd_salt("kolejka123456")},
        identity: :unique_email
      )
    end

    kira = register.("kinga@biurocyfrowe.pl")
    tomek = register.("tomasz@biurocyfrowe.pl")
    sable = register.("sabina@biurocyfrowe.pl")
    jules = register.("julia@biurocyfrowe.pl")
    maren = register.("marek@biurocyfrowe.pl")
    wiki = register.("wiktoria@biurocyfrowe.pl")

    # The assistant and the AI texts work only for a company whose owner accepted the legal texts.
    kira =
      Ash.Seed.update!(kira, %{
        system_role: :superuser,
        terms_accepted_at: DateTime.utc_now(:second),
        terms_accepted_version: Firmowid.Core.Terms.version()
      })

    tomek = Ash.Seed.update!(tomek, %{system_role: :user})

    sable = Ash.Seed.update!(sable, %{system_role: :user})

    jules = Ash.Seed.update!(jules, %{system_role: :user})

    maren = Ash.Seed.update!(maren, %{system_role: :user})

    wiki = Ash.Seed.update!(wiki, %{system_role: :user})

    %{kira: kira, tomek: tomek, sable: sable, jules: jules, maren: maren, wiki: wiki}
  end

  # ===========================================================================
  # Organization — Biuro Cyfrowe
  # ===========================================================================

  defp seed_organization(kira) do
    Ash.Seed.seed!(
      CoreOrganization,
      %{
        # Fixed so config/dev.exs and config/test.exs can name it as the Firmowid seller.
        id: "00000000-0000-0000-0000-000000000001",
        name: "Biuro Cyfrowe spółka z ograniczoną odpowiedzialnością",
        display_name: "Biuro Cyfrowe",
        onboarding_completed_at: DateTime.utc_now(),
        # The demo company shows every feature, so its plan is the one that includes them all.
        billing_plan: :firma,
        nip: "6161525811",
        address: "ul. Marszałkowska 11/4, 00-624 Warszawa",
        owner_id: kira.id,
        legal_form: :limited_company
      }
    )
  end

  defp seed_org_membership(bytecraft, users) do
    Map.new(users, fn {key, user} ->
      member =
        Helpers.seed_member!(
          user.id,
          bytecraft.id,
          Map.fetch!(@roles, key),
          Map.fetch!(@profiles, key)
        )

      {key, %{user | member: member}}
    end)
  end

  # ===========================================================================
  # Counterparties
  # ===========================================================================

  defp seed_counterparties(bytecraft) do
    ghostpet =
      get_or_seed_counterparty!(bytecraft.id, %{
        type: :company,
        tax_id: "US-EIN-47-8830291",
        full_name: "GhostPet Inc.",
        display_name: "GhostPet",
        address: "440 N Barranca Ave #7658\nCovina, CA 91723",
        country: "US",
        email: "billing@ghostpet.ai",
        phone: "+1 626 555 0147",
        description: "AI conversations with deceased pets. The parrot module is haunted."
      })

    flatearth =
      get_or_seed_counterparty!(bytecraft.id, %{
        type: :company,
        full_name: "FlatEarth Dating Ltd.",
        display_name: "FlatMate",
        address: "17 Fictitious Lane\nLondon EC2A 4NE",
        country: "GB",
        email: "accounts@flatmate.earth",
        phone: "+44 20 7946 0958",
        description: "Dating app for flat earthers. Kinga built the disc map. 200k users."
      })

    taco =
      get_or_seed_counterparty!(bytecraft.id, %{
        type: :company,
        tax_id: "317256842",
        full_name: "TacoOverflow Inc.",
        display_name: "TacoOverflow",
        address: "Friedrichstraße 123\n10117 Berlin",
        country: "DE",
        email: "invoices@tacooverflow.dev",
        phone: "+49 30 555 0199",
        description: "Stack Overflow clone but with taco recipes. Deployed on a Raspberry Pi taped to a microwave."
      })

    samsung =
      get_or_seed_counterparty!(bytecraft.id, %{
        type: :company,
        tax_id: "12312312",
        full_name: "Samsung",
        display_name: "Samsung",
        address: "Huwaeng 12321/321\nSeoul",
        country: "KR",
        email: "billing@samsung.example",
        phone: "+82 2 555 0101",
        description: "Koreański kontrahent testowy do scenariuszy dopasowywania po znormalizowanym NIP/VAT-ID."
      })

    polnocny_kod =
      get_or_seed_counterparty!(bytecraft.id, %{
        type: :company,
        tax_id: "9876543210",
        full_name: "Północny Kod spółka z ograniczoną odpowiedzialnością",
        display_name: "Północny Kod",
        address: "ul. Warmińska 18/4\n80-857 Gdańsk",
        country: "PL",
        email: "faktury@polnocnykod.example",
        phone: "+48 58 555 01 42",
        description: "Polska firma technologiczna tworząca oprogramowanie dla logistyki miejskiej."
      })

    %{
      ghostpet: ghostpet,
      flatearth: flatearth,
      taco: taco,
      samsung: samsung,
      polnocny_kod: polnocny_kod
    }
  end

  # ===========================================================================
  # Projects
  # ===========================================================================

  defp seed_projects(bytecraft, users, counterparties) do
    tenant = bytecraft.id

    firmowid = seed_project!(tenant, "Firmowid", nil)
    ghostpet = seed_project!(tenant, "GhostPet", counterparties.ghostpet.id)
    flatmate = seed_project!(tenant, "FlatMate", counterparties.flatearth.id)
    taco = seed_project!(tenant, "TacoOverflow", counterparties.taco.id)

    project_users = %{
      firmowid => [users.kira.member.id, users.tomek.member.id],
      ghostpet => [users.tomek.member.id, users.maren.member.id],
      flatmate => [users.kira.member.id, users.sable.member.id],
      taco => [users.jules.member.id, users.maren.member.id, users.tomek.member.id]
    }

    for {project, member_ids} <- project_users do
      Enum.each(member_ids, fn member_id ->
        if is_nil(find_project_user(tenant, project.id, member_id)) do
          Ash.Seed.seed!(
            ProjectUser,
            %{project_id: project.id, member_id: member_id, organization_id: tenant},
            tenant: tenant
          )
        end
      end)
    end

    %{firmowid: firmowid, ghostpet: ghostpet, flatmate: flatmate, taco: taco}
  end

  # ===========================================================================
  # Mock blob (placeholder PDF for cost invoices)
  # ===========================================================================

  defp seed_blob(bytecraft) do
    Helpers.seed_blob!(
      %{
        blob_path: "4ff0d0b1-3298-4b80-9d53-a71d0efc4cad/seed-invoice-placeholder.pdf",
        blob_checksum: "ff2c9062d9a8189522a59805210ebe5d2211e5868d724a47863a0b740d6892b6",
        original_filename: "seed-invoice-placeholder.pdf"
      },
      bytecraft.id
    )
  end

  # ===========================================================================
  # KSeF credential — a self-signed seal for Biuro Cyfrowe, which only the test environment accepts
  # ===========================================================================

  defp seed_ksef_credential(bytecraft) do
    # A certificate with 30 days left would be rolled over by the nightly job.
    {seal, seal_key} = KsefTestHelpers.company_seal(bytecraft.nip, 365)

    Ash.Seed.upsert!(
      Credential,
      %{
        organization_id: bytecraft.id,
        status: :working,
        auth_type: :certificate,
        credentials: KsefTestHelpers.certificate_credentials(seal, seal_key),
        expires_on: CredentialMetadata.valid_until(seal)
      },
      identity: :unique_organization
    )

    seed_ksef_fetch(bytecraft)
  end

  # The finished job of a fetch, from which `Firmowid.Ksef.last_cost_fetch_at/2` tells its time.
  defp seed_ksef_fetch(bytecraft) do
    %{
      "action" => "poll_export",
      "organization_id" => bytecraft.id,
      "subject_type" => "Subject2"
    }
    |> FetchWorker.new(meta: %{is_truncated: false})
    |> Ecto.Changeset.change(
      state: "completed",
      attempted_at: DateTime.utc_now(),
      completed_at: DateTime.utc_now()
    )
    |> Repo.insert!(prefix: "oban")
  end

  # ===========================================================================
  # Bank accounts — 5 currencies across 2 institutions
  # ===========================================================================

  defp seed_bank_accounts(bytecraft) do
    tenant = bytecraft.id

    mock_requisition =
      Helpers.seed_requisition!(
        "b42a914c-d658-46bb-ab4c-950967fbebe1",
        tenant,
        Helpers.valid_consent()
      )

    now = DateTime.utc_now()

    # Only the euro account was fetched within the last hour, so the banks can be asked about the others.
    five_hours_ago = DateTime.shift(now, hour: -5)

    # The consent ended, so the inbox and the assistant say that its transfers are missing.
    ended_requisition =
      Helpers.seed_requisition!("b42a914c-d658-46bb-ab4c-950967fbebe2", tenant, %{
        status: :expired,
        access_expires_at: now |> DateTime.shift(day: -6) |> DateTime.truncate(:second),
        remote_deleted_at: now |> DateTime.shift(day: -6) |> DateTime.truncate(:second)
      })

    ing_base = %{
      institution_id: "ING_PL_INGBPLPW",
      institution_name: "ING Bank Śląski",
      owner_name: "Biuro Cyfrowe sp. z o.o.",
      requisition_id: mock_requisition.id
    }

    pln =
      Helpers.seed_bank_account!(
        Map.merge(ing_base, %{
          iban: "PL97105000997603123456789012",
          gocardless_id: "c5831186-ca3e-4edc-a4f5-a48b1d1ead51",
          currency: "PLN",
          is_default: true
        }),
        tenant,
        five_hours_ago
      )

    eur =
      Helpers.seed_bank_account!(
        Map.merge(ing_base, %{
          iban: "PL85105000997603123456789013",
          gocardless_id: "c5831186-ca3e-4edc-a4f5-a48b1d1ead52",
          currency: "EUR",
          is_default: false
        }),
        tenant
      )

    usd =
      Helpers.seed_bank_account!(
        Map.merge(ing_base, %{
          iban: "PL42105000997603123456789014",
          gocardless_id: "c5831186-ca3e-4edc-a4f5-a48b1d1ead53",
          currency: "USD",
          is_default: false
        }),
        tenant,
        five_hours_ago
      )

    gbp =
      Helpers.seed_bank_account!(
        Map.merge(ing_base, %{
          iban: "PL19105000997603123456789015",
          gocardless_id: "c5831186-ca3e-4edc-a4f5-a48b1d1ead54",
          currency: "GBP",
          is_default: false,
          # The bank refuses another synchronization of this one until the evening.
          sync_limited_until: DateTime.shift(DateTime.utc_now(:second), hour: 6)
        }),
        tenant,
        five_hours_ago
      )

    thb =
      Helpers.seed_bank_account!(
        %{
          iban: "PL73116022020000000512345678",
          institution_id: "BANK_MILLENNIUM_BIGBPLPW",
          institution_name: "Bank Millennium",
          owner_name: "Biuro Cyfrowe sp. z o.o.",
          gocardless_id: "c5831186-ca3e-4edc-a4f5-a48b1d1ead55",
          currency: "THB",
          is_default: false,
          requisition_id: ended_requisition.id
        },
        tenant,
        DateTime.shift(now, day: -6)
      )

    accounts = %{pln: pln, eur: eur, usd: usd, gbp: gbp, thb: thb}
    Enum.each([pln, eur, usd, gbp], &seed_bank_sync/1)
    accounts
  end

  # The bank is asked about every two days.
  defp seed_bank_sync(account) do
    Ash.Seed.seed!(Event, %{
      organization_id: account.organization_id,
      record_id: account.id,
      resource: BankAccount,
      action: :sync_from_gocardless,
      action_type: :update,
      occurred_at: DateTime.shift(DateTime.utc_now(), day: -1)
    })
  end

  defp get_or_seed_counterparty!(org_id, attrs) do
    case find_counterparty(org_id, attrs) do
      nil ->
        # Seeding skips the create action, which stores the identifier invoices are linked by.
        attrs =
          Map.merge(attrs, %{
            organization_id: org_id,
            normalized_tax_id: IdentifierNormalization.normalize_tax_id(attrs[:tax_id], attrs[:country])
          })

        Ash.Seed.seed!(Counterparty, attrs, tenant: org_id)

      counterparty ->
        ensure_counterparty_country!(counterparty, attrs[:country], org_id)
    end
  end

  defp ensure_counterparty_country!(%{country: nil} = counterparty, country, org_id) when is_binary(country) do
    counterparty
    |> Ash.Changeset.for_update(:update, %{country: country}, tenant: org_id, actor: @seed_actor)
    |> Ash.update!()
  end

  defp ensure_counterparty_country!(counterparty, _country, _org_id), do: counterparty

  defp find_counterparty(org_id, attrs) do
    query =
      cond do
        attrs[:tax_id] && attrs[:tax_id] != "" ->
          Ash.Query.filter(
            Counterparty,
            tax_id == ^attrs[:tax_id] and organization_id == ^org_id
          )

        attrs[:display_name] ->
          Ash.Query.filter(
            Counterparty,
            display_name == ^attrs[:display_name] and organization_id == ^org_id
          )

        true ->
          nil
      end

    case query do
      nil ->
        nil

      query ->
        query = Ash.Query.limit(query, 1)

        case Ash.read(query, tenant: org_id, actor: @seed_actor) do
          {:ok, [counterparty | _]} -> counterparty
          _ -> nil
        end
    end
  end

  defp seed_project!(tenant, name, counterparty_id) do
    tag_definition =
      Ash.Seed.upsert!(
        TagDefinition,
        %{name: name, organization_id: tenant},
        identity: :unique_name_per_org,
        tenant: tenant
      )

    project_attrs =
      then(
        %{name: name, organization_id: tenant, tag_definition_id: tag_definition.id},
        fn attrs ->
          if counterparty_id, do: Map.put(attrs, :counterparty_id, counterparty_id), else: attrs
        end
      )

    case find_project(tenant, name) do
      nil -> Ash.Seed.seed!(Project, project_attrs, tenant: tenant)
      project -> project
    end
  end

  defp find_project(tenant, name) do
    query =
      Project
      |> Ash.Query.filter(organization_id == ^tenant and name == ^name)
      |> Ash.Query.limit(1)

    case Ash.read(query, tenant: tenant, actor: @seed_actor) do
      {:ok, [project | _]} -> project
      _ -> nil
    end
  end

  defp find_project_user(tenant, project_id, member_id) do
    query =
      ProjectUser
      |> Ash.Query.filter(organization_id == ^tenant and project_id == ^project_id and member_id == ^member_id)
      |> Ash.Query.limit(1)

    case Ash.read(query, tenant: tenant, actor: @seed_actor) do
      {:ok, [project_user | _]} -> project_user
      _ -> nil
    end
  end
end
