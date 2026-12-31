class StoredFilesController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list, except: :download
  before_action :set_file, only: %i[show download destroy]

  def index
    @usage = StoredFile.usage
  end

  def create
    upload = params[:file]
    return reject("Pick a file first.") unless upload.respond_to?(:read)
    if upload.size > StoredFile::MAX_BYTES
      return reject("Too large (#{helpers.number_to_human_size(upload.size)}). " \
                    "Max #{helpers.number_to_human_size(StoredFile::MAX_BYTES)}: " \
                    "the body is one kv value, and NodeDB's WAL caps a write at about 2 MB.")
    end

    file = StoredFile.store!(upload)
    redirect_to stored_file_path(file), notice: "Stored #{file.filename.truncate(80)}."
  rescue ActiveRecord::RecordInvalid => e
    reject(e.message)
  end

  def show
    @body = @file.body
  end

  # Always an attachment. An uploaded page that renders here runs its scripts
  # with the rights of this app.
  def download
    body = @file.body
    return redirect_to(stored_file_path(@file), alert: "The kv engine has no body for this file.") if body.nil?

    send_data body, filename: @file.filename, type: @file.content_type.presence || "application/octet-stream", disposition: "attachment"
  end

  def destroy
    @file.purge!
    redirect_to stored_files_path, notice: "Deleted #{@file.filename.truncate(80)}.", status: :see_other
  end

  private

  def load_list
    @files = paginate(StoredFile.order(uploaded_at: :desc, id: :asc), path: stored_files_path)
    render_list_page
  end

  def set_file
    @file = StoredFile.find_by(id: params[:id].to_s)
    return if @file

    load_list unless @files
    render_missing StoredFile, "file", back: stored_files_path
  end

  def reject(message)
    redirect_to stored_files_path, alert: message
  end
end
