# Stored procedures and a trigger. The list shows the stock. The forms
# CALL move_stock (IF, RAISE EXCEPTION) and receive_pallets (a FOR loop),
# and the stock_audit trigger writes an audit row for each stock change.
# A refused move shows the procedure's exception.
class ProceduresController < ApplicationController
  layout "split"

  before_action :ensure_demo, only: %i[index move receive]

  def index
    @items = paginate(Warehouse.items, path: procedures_path)
    @moves = Warehouse.moves
    render_list_page
  end

  def move
    error = Warehouse.move!(params[:from].to_s, params[:to].to_s, params[:amount])
    redirect_to procedures_path, **(error ? { alert: "Refused: #{error}" } : { notice: "Moved #{params[:amount].to_i} from #{params[:from]} to #{params[:to]}." })
  end

  def receive
    error = Warehouse.receive!(params[:sku].to_s, params[:pallets], params[:per_pallet])
    redirect_to procedures_path, **(error ? { alert: "Refused: #{error}" } : { notice: "Received #{helpers.pluralize(params[:pallets].to_i, "pallet")} of #{params[:per_pallet].to_i} #{params[:sku]}." })
  end

  def reset
    Warehouse.reset!
    redirect_to procedures_path, notice: "Reset the stock and cleared the audit log."
  end

  private

  def ensure_demo
    Warehouse.ensure!
  rescue StandardError => e
    Rails.logger.warn("ProceduresController#ensure_demo: #{e.class}: #{e.message.strip}")
  end
end
