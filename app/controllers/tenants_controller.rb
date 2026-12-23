# NodeDB multi-tenancy demo: provision tenants + tenant-bound users
# over the app's superuser connection, then work inside a tenant's
# isolation boundary through a per-request tenant session (see
# TenantSession for the approach notes).
class TenantsController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list
  before_action :set_tenant, only: %i[show add_note]

  # A lost connection gets its own page. It is no isolation proof.
  rescue_from PG::ConnectionBad, PG::UnableToSend, with: :session_error

  def index; end

  def show
    session = @tenant.session
    @collections     = session.collections
    @notes           = session.notes
    @isolation_error = session.isolation_error
    @counters        = @tenant.counters
  end

  def create
    tenant = Tenant.provision!(params[:name].to_s.strip.downcase)
    redirect_to tenant_path(tenant), notice: "Tenant '#{tenant.id}' provisioned."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to tenants_path, alert: "Failed: #{e.record.errors.full_messages.to_sentence}"
  end

  def add_note
    @tenant.session.add_note!(params[:body].presence || "hello from #{@tenant.id}")
    redirect_to tenant_path(@tenant), notice: "Note written inside tenant '#{@tenant.id}'."
  end

  private

  def session_error(error)
    @session_error = error.message.strip
    render :session_error, status: :service_unavailable
  end

  def load_list
    @list        = Tenant.order(:id)
    @tenants     = @list.to_a
    @server_rows = safe_counters
  end

  def set_tenant
    @tenant = Tenant.find_by(id: params[:id].to_s)
    render_missing Tenant, "tenant", back: tenants_path unless @tenant
  end

  # SHOW TENANTS rows keyed by name; fails closed on stricter builds.
  def safe_counters
    ActiveRecord::Base.connection.execute("SHOW TENANTS").to_a
                      .index_by { |r| r["name"] }
  rescue StandardError
    {}
  end
end
