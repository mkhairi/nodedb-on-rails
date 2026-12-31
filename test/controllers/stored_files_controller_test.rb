require "test_helper"

class StoredFilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @names = []
    skip_if_daemon_down!
  end

  # Only the files of the test. The seeded ones stay.
  teardown do
    @names.each { |name| StoredFile.where(filename: name).each(&:purge!) }
  end

  # Uploads through the form and returns the metadata row.
  def upload(body, type, ext = "bin")
    name = "t_#{SecureRandom.hex(4)}.#{ext}"
    @names << name
    post stored_files_path, params: { file: Rack::Test::UploadedFile.new(StringIO.new(body), type, original_filename: name) }
    StoredFile.find_by(filename: name)
  end

  test "the list shows every file and the default pane sums the storage per type" do
    type  = "text/x-usage-#{SecureRandom.hex(3)}"
    files = [ upload("x" * 10, type), upload("x" * 11, type) ]

    get stored_files_path
    assert_response :success
    assert_split detail: /Report attachments in two engines/
    files.each { |file| assert_select row(stored_file_path(file)), text: /#{file.filename}.*#{type}.*1\d Bytes/m }
    assert_select "#usage pre", text: StoredFile::USAGE_SQL
    cells = css_select("#usage tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
    assert_includes cells, [ type, "2", "21 Bytes" ]
    assert_select "#list-pane #upload[data-turbo-frame=_top] input[type=file][name=file]", 1
    assert_select "#list-pane .query-line code", text: StoredFile.order(uploaded_at: :desc, id: :asc).limit(50).offset(0).to_sql
  end

  test "upload, open, download and delete keep every byte" do
    binary = (0..255).to_a.pack("C*") * 40 # 10 KB of every byte value
    file   = upload(binary, "application/octet-stream")
    assert_redirected_to stored_file_path(file)
    assert_equal binary.bytesize, file.byte_size.to_i

    follow_redirect!
    assert_split detail: /Stored #{file.filename}/
    assert_select "#{row(stored_file_path(file))}[aria-current=page]", 1
    assert_select "#detail #preview", text: /No preview for application\/octet-stream/
    assert_select "#detail #metadata td", text: file.id
    assert_select "#detail pre", text: FileBlob.read_sql(file.id)
    assert_select "#detail a[data-turbo=false][href='#{download_stored_file_path(file)}']", text: /Download/

    get download_stored_file_path(file)
    assert_response :success
    assert_equal binary.b, response.body.b, "kv round-trip corrupted the payload"

    delete stored_file_path(file)
    assert_redirected_to stored_files_path
    assert_nil StoredFile.find_by(id: file.id)
    assert_nil FileBlob.kv_get(file.id)
  end

  test "an uploaded page is an attachment and its source shows as text" do
    file = upload("<script>alert(1)</script>", "text/html", "html")
    get download_stored_file_path(file, inline: 1)
    assert_match(/\Aattachment/, response.headers["Content-Disposition"])
    assert_equal "nosniff", response.headers["X-Content-Type-Options"]

    get stored_file_path(file)
    assert_select "#preview pre", text: "<script>alert(1)</script>"
    assert_select "#preview script", 0
  end

  test "the preview depends on the type and on the bytes" do
    # 4096 is no multiple of 3, so the cut falls inside a character.
    get stored_file_path(upload("€" * 2000, "text/plain", "txt"))
    assert_select "#preview h3", text: /the first 4 KB of 5.86 KB/
    assert_equal "€" * 1365, css_select("#preview pre").text

    get stored_file_path(upload("", "text/plain", "txt"))
    assert_select "#preview", text: /This file is empty/

    get stored_file_path(upload("\xFF\xFE\x00".b, "text/plain", "txt"))
    assert_select "#preview", text: /No preview for text\/plain/

    file = upload("not a picture", "image/png", "png")
    get stored_file_path(file)
    assert_select "#preview img[src='#{download_stored_file_path(file)}'][alt]", 1

    get stored_file_path(upload("<svg xmlns='http://www.w3.org/2000/svg'/>", "image/svg+xml", "svg"))
    assert_select "#preview img", 0
    assert_select "#preview", text: /No preview for image\/svg\+xml/
  end

  test "a row without a content type downloads as bytes" do
    file = upload("typeless", "text/plain", "txt")
    StoredFile.where(id: file.id).update_all(content_type: nil)
    get download_stored_file_path(file)
    assert_response :success
    assert_equal [ "application/octet-stream", "typeless" ], [ response.media_type, response.body ]
  end

  test "a row without a body says so and offers no download" do
    file = upload("gone", "text/plain", "txt")
    FileBlob.kv_delete(file.id)
    get stored_file_path(file)
    assert_response :success
    assert_select "#preview .alert", text: /no body for this file/
    assert_select "#detail a", text: /Download/, count: 0
    get download_stored_file_path(file)
    assert_redirected_to stored_file_path(file)
  end

  test "an unknown id answers 404 beside the list" do
    [ stored_file_path("nope"), download_stored_file_path("nope") ].each do |path|
      get path
      assert_response :not_found
      assert_split detail: /No file has this id/
    end
    delete stored_file_path("nope")
    assert_response :not_found
  end

  test "rejects a body over the kv cap and a request without a file" do
    assert_nil upload("x" * (StoredFile::MAX_BYTES + 1), "text/plain", "txt")
    assert_redirected_to stored_files_path
    assert_match(/Too large/, flash[:alert])

    [ {}, { file: "" }, { file: "a string" } ].each do |params|
      post stored_files_path, params: params
      assert_redirected_to stored_files_path
      assert_equal "Pick a file first.", flash[:alert]
    end
  end
end
