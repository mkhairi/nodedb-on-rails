class CrdtNotesController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list
  before_action :set_note, only: %i[show update destroy]

  def index; end

  def show; end

  def new
    @note = CrdtNote.new
  end

  # The controller makes the id, so a write never carries a client id.
  def create
    title, body = params.expect(crdt_note: %i[title body]).values_at(:title, :body)
    @note = CrdtNote.new(id: "note-#{SecureRandom.hex(4)}", title: title.to_s.strip, body: body.to_s.strip)
    if @note.save
      redirect_to crdt_note_path(@note), notice: "Added #{@note.id}."
    else
      render :new, status: :unprocessable_entity
    end
  end

  # Changes one field, title or body, and reports the state size around it.
  def update
    field = params[:field].to_s
    unless CrdtNote::FIELDS.include?(field)
      return redirect_to(crdt_note_path(@note), alert: "Field must be one of #{CrdtNote::FIELDS.join(', ')}. Example: title.")
    end

    result = CrdtNote.edit_field!(@note.id, field, params[:value].to_s.strip)
    raise ActiveRecord::RecordNotFound unless result[:after]

    redirect_to crdt_note_path(@note), notice: edit_notice(field, result)
  rescue ActiveRecord::RecordInvalid => e
    @note = e.record
    render :show, status: :unprocessable_entity
  rescue ActiveRecord::RecordNotFound # another request deleted the note during the edit
    render_missing(CrdtNote, "note", back: crdt_notes_path)
  end

  def destroy
    @note.destroy
    redirect_to crdt_notes_path, notice: "Deleted #{@note.id}.", status: :see_other
  end

  private

  def load_list
    @notes = paginate(CrdtNote.order(:id), path: crdt_notes_path)
    render_list_page
  end

  def set_note
    @note = CrdtNote.find_by(id: params[:id].to_s)
    return render_missing(CrdtNote, "note", back: crdt_notes_path) unless @note

    @state = CrdtNote.state_size(@note.id) if action_name != "destroy"
  end

  # The verb follows the numbers: a shorter value can shrink the state.
  def edit_notice(field, result)
    before, after = result.values_at(:before, :after)
    return "No change to the #{field}, so no UPDATE. The state stays at #{before} bytes." unless result[:changed]

    verb = if after > before then "grew from #{before} to"
    elsif after < before then "shrank from #{before} to"
    else "stayed at"
    end
    "Updated the #{field}. The state #{verb} #{after} bytes."
  end
end
