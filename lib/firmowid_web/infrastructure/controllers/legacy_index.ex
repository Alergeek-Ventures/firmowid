defmodule FirmowidWeb.Infrastructure.Controllers.LegacyIndex do
  @moduledoc """
  Redirects legacy URLs: `/index.html` to the root path, the former invoicing
  feature pages to `/ksef`, `/funkcje/urlopy` to `/funkcje/zespol`,
  `/funkcje/asystent` to `/funkcje/claude-chatgpt-mcp`, `/funkcje/projekty`
  to `/funkcje/czas-pracy`, `/funkcje/open-source` to `/open-source` and merged
  guides to the guides that replaced them.
  """
  use FirmowidWeb, :controller

  @doc """
  Permanently redirects `/index.html` to `/`.
  """
  def index(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/")
  end

  @doc """
  Permanently redirects `/funkcje/faktury-ksef` and `/funkcje/fakturowanie` to `/ksef`.
  """
  def invoicing(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/ksef")
  end

  @doc """
  Permanently redirects `/funkcje/urlopy` to the team page, which covers leave requests.
  """
  def leave(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/funkcje/zespol")
  end

  @doc """
  Permanently redirects `/funkcje/asystent` to the AI page, which covers the assistant.
  """
  def assistant(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/funkcje/claude-chatgpt-mcp")
  end

  @doc """
  Permanently redirects `/funkcje/projekty` to `/funkcje/czas-pracy`.
  """
  def projects(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/funkcje/czas-pracy")
  end

  @doc """
  Permanently redirects `/poradnik/alternatywa-dla-wfirmy` to the comparison of Firmowid and
  Wfirma, which replaced it.
  """
  def wfirma_alternative(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/firmowid-a-wfirma")
  end

  @doc """
  Permanently redirects `/poradnik/program-do-faktur-bez-abonamentu` to the
  guide on free KSeF programs, which answers the same queries.
  """
  def free_programs(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/darmowe-programy-ksef")
  end

  @doc """
  Permanently redirects `/poradnik/alternatywa-dla-infaktu` to the comparison of Firmowid and
  inFakt, which replaced it.
  """
  def infakt_alternative(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/firmowid-a-infakt")
  end

  @doc """
  Permanently redirects the guides on buying a KSeF program and on the mobile
  app to the guide comparing the ministry tools, banks and programs.
  """
  def ministry_tools(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/ksef-w-banku-aplikacja-mf-czy-program")
  end

  @doc """
  Permanently redirects `/poradnik/alternatywa-dla-fakturowni` to the comparison of Firmowid and
  Fakturownia, which replaced it.
  """
  def fakturownia_alternative(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/firmowid-a-fakturownia")
  end

  @doc """
  Permanently redirects the guide on KSeF invoices with ChatGPT and Claude to
  the guide on invoices in ChatGPT, which answers the same queries.
  """
  def ai_guide(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/faktura-w-chatgpt-ksef")
  end

  @doc """
  Permanently redirects `/funkcje/open-source` to `/open-source`, where the
  open-source feature page lives.
  """
  def open_source(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/open-source")
  end

  @doc """
  Permanently redirects the guide on a service firm founded in 2027 to the
  guide on KSeF from 1 January 2027, which now has a section on new firms.
  """
  def service_firm_2027(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/ksef-od-1-stycznia-2027-male-firmy")
  end

  @doc """
  Permanently redirects the guide on a program for a service firm to the guide
  on choosing an invoicing program, which now has a section for service firms.
  """
  def service_firm_program(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/poradnik/jak-wybrac-program-do-faktur")
  end
end
