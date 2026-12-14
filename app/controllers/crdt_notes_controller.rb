class CrdtNotesController < ApplicationController
  # The collection state is read through the first note. Every live id
  # returns the same snapshot on NodeDB build 05905cb68.
  def index
    @notes     = CrdtNote.listing
    @state_id  = @notes.first&.id
    @state_sql = CrdtNote.state_sql(@state_id) if @state_id
    @state     = CrdtNote.state_size(@state_id) if @state_id
  rescue => e
    @error   = e.message
    @notes ||= []
  end

  # The controller makes the id, so a write never carries a client id.
  def create
    title, body = params[:title].to_s.strip, params[:body].to_s.strip
    errors = field_errors("title" => title, "body" => body)
    return redirect_to(crdt_notes_path, alert: errors.join(" ")) if errors.any?

    note = CrdtNote.create!(id: "note-#{SecureRandom.hex(4)}", title: title, body: body)
    redirect_to crdt_notes_path, notice: "Added #{note.id}. State is #{CrdtNote.state_size(note.id)} bytes."
  rescue => e
    redirect_to crdt_notes_path, alert: "Add failed: #{e.message}"
  end

  # Changes one field, title or body, and reports the state size around it.
  def update
    id, field, value = params[:id].to_s, params[:field].to_s, params[:value].to_s.strip
    unless CrdtNote::FIELDS.include?(field)
      return redirect_to(crdt_notes_path, alert: "Field must be one of #{CrdtNote::FIELDS.join(', ')}. Example: title.")
    end
    errors = field_errors(field => value)
    return redirect_to(crdt_notes_path, alert: errors.join(" ")) if errors.any?

    result = CrdtNote.edit_field!(id, field, value)
    redirect_to crdt_notes_path, notice: edit_notice(id, field, result)
  rescue ActiveRecord::RecordNotFound
    redirect_to crdt_notes_path, alert: "No note with id #{id}."
  rescue => e
    redirect_to crdt_notes_path, alert: "Update failed: #{e.message}"
  end

  # DELETE leaves the note's history in the collection state.
  def destroy
    removed = CrdtNote.where(id: params[:id].to_s).delete_all
    if removed.zero?
      redirect_to crdt_notes_path, alert: "No note with id #{params[:id]}. It is gone already.", status: :see_other
    else
      redirect_to crdt_notes_path, notice: "Deleted #{params[:id]}.", status: :see_other
    end
  rescue => e
    redirect_to crdt_notes_path, alert: "Delete failed: #{e.message}", status: :see_other
  end

  private

  def field_errors(values)
    errors = []
    if values.key?("title")
      title = values["title"]
      errors << "Title is required. Example: North ridge camp." if title.empty?
      errors << "Title must be at most #{CrdtNote::TITLE_MAX} characters (got #{title.length})." if title.length > CrdtNote::TITLE_MAX
    end
    if values.key?("body") && values["body"].length > CrdtNote::BODY_MAX
      errors << "Body must be at most #{CrdtNote::BODY_MAX} characters (got #{values['body'].length})."
    end
    errors
  end

  # The verb follows the numbers: a shorter value can shrink the state.
  def edit_notice(id, field, result)
    before, after = result.values_at(:before, :after)
    return "No change to #{field} of #{id}. State stays at #{before} bytes." unless result[:changed]

    verb = if after > before then "grew from #{before} to"
           elsif after < before then "shrank from #{before} to"
           else "stayed at"
           end
    "Updated #{field} of #{id}. State #{verb} #{after} bytes."
  end
end
