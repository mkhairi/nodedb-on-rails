# Typeguards and schema graduation demo. profiles starts schemaless with
# a typeguard that validates writes (types, REQUIRED, CHECK, DEFAULT)
# while unknown fields still pass. "Graduate" runs CONVERT COLLECTION
# profiles TO document_strict, turning the guarded fields into real
# columns. "Reset" recreates the schemaless collection so the demo
# repeats. A rejected write shows the server's error.
class TypeguardsController < ApplicationController
  layout "split"

  before_action :ensure_demo, only: %i[index create]
  before_action :load_state, only: :index

  def index; end

  def create
    error = TypeguardDemo.add!(params.permit(:email, :age, :role).to_h)
    redirect_to typeguards_path, **(error ? { alert: "Rejected: #{error}" } : { notice: "Profile added." })
  end

  def graduate
    return redirect_to typeguards_path, notice: "Already graduated." if TypeguardDemo.strict?

    error = TypeguardDemo.graduate!
    redirect_to typeguards_path,
      **(error ? { alert: "Graduation failed: #{error}" } : { notice: "Graduated profiles to document_strict." })
  end

  def reset
    TypeguardDemo.reset!
    redirect_to typeguards_path, notice: "Reset profiles to schemaless with its typeguard."
  end

  private

  # Create the typeguard on first visit (or after a schema-load path left
  # the bare collection). Skip once graduated.
  def ensure_demo
    TypeguardDemo.ensure! unless TypeguardDemo.strict?
  rescue StandardError => e
    Rails.logger.warn("TypeguardsController#ensure_demo: #{e.class}: #{e.message.strip}")
  end

  def load_state
    @strict     = TypeguardDemo.strict?
    @typeguards = TypeguardDemo.typeguards unless @strict
    @columns    = TypeguardDemo.columns if @strict
    @profiles   = paginate(TypeguardDemo.rows, path: typeguards_path)
    render_list_page
  end
end
