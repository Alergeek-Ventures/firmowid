# Seed data for the Firmowid development environment.
#
# The seed modules are organized by concern:
#
#   seeds/helpers.exs    — date utilities, idempotent insert helpers
#   seeds/bytecraft.exs  — Biuro Cyfrowe org, users, counterparties, projects, bank accounts
#   seeds/month_m2.exs   — 2 months ago: fully matched revenue, costs, THB, tags
#   seeds/month_m1.exs   — 1 month ago: fully matched revenue, costs, THB, tags
#   seeds/month_m0.exs   — current month: unmatched transactions, KSeF showcase, 1 matched entry
#   seeds/timetracker.exs — salaries, time tracking sessions, hours records
#   seeds/delegations.exs — example business trips and settlement expenses
#   seeds/inventory.exs  — example equipment issued to employees, with a return and liquidations
#   seeds/voidstack.exs  — VoidStack Labs evil org for authorization testing
#   seeds/cafe.exs       — Kawiarnia Ziarno: small café with 10 months of unclassified data
#
# Run with: mix run priv/repo/seeds.exs
#
# If the Biuro Cyfrowe org already exists the database is considered seeded
# and the entire script is a no-op (fast early exit).

alias Firmowid.Core.Organization, as: CoreOrganization
alias Firmowid.Seeds.Bytecraft
alias Firmowid.Seeds.Cafe
alias Firmowid.Seeds.Delegations
alias Firmowid.Seeds.Inventory, as: InventorySeeds
alias Firmowid.Seeds.MonthM0
alias Firmowid.Seeds.MonthM1
alias Firmowid.Seeds.MonthM2
alias Firmowid.Seeds.SalaryMatching
alias Firmowid.Seeds.Timetracker, as: TimetrackerSeeds
alias Firmowid.Seeds.Voidstack

require Ash.Query

# Printing every seed query more than doubles the seeding time.
Logger.configure(level: :info)

seeds_dir = Path.join(__DIR__, "seeds")

for file <-
      ~w(helpers bytecraft month_m2 month_m1 month_m0 timetracker salary_matching delegations inventory voidstack cafe) do
  Code.require_file("#{file}.exs", seeds_dir)
end

already_seeded? =
  CoreOrganization
  |> Ash.Query.filter(nip == ^"6161525811")
  |> Ash.exists?(authorize?: false)

if already_seeded? do
  IO.puts("[seeds] Database already seeded — skipping")
else
  # — Primary organization: Biuro Cyfrowe —
  ctx = Bytecraft.seed!()

  # — Monthly financial data (newest → oldest for tagging context) —
  MonthM2.seed!(ctx)
  MonthM1.seed!(ctx)
  MonthM0.seed!(ctx)

  # — Timetracker: employment contracts, salaries, sessions, hours records —
  TimetrackerSeeds.seed!(ctx)
  SalaryMatching.seed!(ctx)

  # — Example delegations for the primary employee —
  Delegations.seed!(ctx)

  # — Example equipment held by employees —
  InventorySeeds.seed!(ctx)

  # — Evil org: VoidStack Labs —
  Voidstack.seed!()

  # — Café: second, non-project business (kira is its admin) —
  Cafe.seed!()
end
