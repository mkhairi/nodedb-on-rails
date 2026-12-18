module PageViewsHelper
  # The pane of a page path: /docs opens /page_views/paths/docs, / opens /page_views/paths.
  def page_pane_path(path, **params)
    page_view_page_path(id: path.to_s.delete_prefix("/").presence, **params)
  end
end
