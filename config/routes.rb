Rails.application.routes.draw do
  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Intro + in-app docs (static; render without a live daemon).
  root "pages#home"
  get "/docs", to: "pages#docs", as: :docs

  # The migrations, models and controller of a demo page, as code.
  get "/source/:demo", to: "sources#show", as: :source

  get "/server_info", to: "server_info#index", as: :server_info

  resources :articles do
    collection do
      get :search
    end
  end

  resources :posts do
    collection do
      get :search
    end
  end

  resources :locations, only: %i[index show new create destroy] do
    collection do
      get :map
      get :near
    end
  end

  # The user types the id of a person, so a dot is part of the id.
  resources :social_nodes, only: %i[index show new create destroy], constraints: { id: %r{[^/]+} } do
    collection do
      post :edge
      get  :graph
      get  :recommend
    end
  end

  # Bitemporal demo: plain AR reads/writes + NodeDB::Bitemporal
  # time-travel reads (versions / history / as_of).
  resources :audit_logs, only: %i[index show new create]

  # Multi-tenancy demo: CREATE TENANT + tenant-bound users; per-request
  # tenant sessions prove the isolation boundary. Provision-only —
  # tenants become undroppable once their built-in admin inherits
  # ownership.
  resources :tenants, only: %i[index show create] do
    member do
      post :add_note
    end
  end

  # Valid-time demo: rate_plans, a bitemporal collection with effective
  # dates on the valid-time axis. AS OF VALID TIME beside AS OF SYSTEM TIME.
  get "/valid_time", to: "valid_times#index", as: :valid_time

  # Schema-graduation demo: profiles starts schemaless with a typeguard
  # (gradual typing), then CONVERT COLLECTION graduates it to strict.
  get  "/typeguards",          to: "typeguards#index",    as: :typeguards
  post "/typeguards",          to: "typeguards#create"
  post "/typeguards/graduate", to: "typeguards#graduate", as: :graduate_typeguards
  post "/typeguards/reset",    to: "typeguards#reset",    as: :reset_typeguards

  # Procedures-and-triggers demo: CALL move_stock / receive_pallets over
  # stock_items, and the stock_audit trigger writes stock_moves.
  get  "/procedures",         to: "procedures#index",   as: :procedures
  post "/procedures/move",    to: "procedures#move",    as: :move_procedures
  post "/procedures/receive", to: "procedures#receive", as: :receive_procedures
  post "/procedures/reset",   to: "procedures#reset",   as: :reset_procedures
  get  "/topics",             to: "topics#index",       as: :topics
  post "/topics/publish",     to: "topics#publish",     as: :publish_topics
  post "/topics/commit",      to: "topics#commit",      as: :commit_topics

  # Spatial heat map: H3 cells over a spatial collection, and an area
  # searched with ST_Within (?area=lng lat,lng lat,...).
  get "/pickups", to: "pickups#index", as: :pickups

  # Row-level security demo: one shared rls_notes collection, an RLS
  # policy owner = $auth.username, a toolbar user switcher. Each demo
  # user reads only their own rows; the "app" view is the superuser.
  get  "/rls",           to: "rls#index",       as: :rls
  get  "/rls/notes/:id", to: "rls#show",        as: :rls_note, constraints: { id: %r{[^/]+} }
  post "/rls/notes",     to: "rls#create_note",  as: :rls_notes

  # KV engine demo. The key is the rest of the URL: a dot stays in it, and a
  # slash travels as %2F. A key named new, . or .. has no pane. A constraint
  # of [^/]+ refuses to generate a URL for a key that holds a slash.
  resources :kv_sessions, only: %i[index show new create destroy], param: :key, constraints: { key: /.+/ } do
    member do
      post :incr       # KV_INCR by +1 or -1 on a whole-number value
    end
    collection do
      post :hit        # KV_INCR page-view counter
      post :rate_check # RATE_CHECK against a per-user budget
      post :rate_burst # RATE_CHECK BURST times in a row
      post :rate_reset
    end
  end

  # File-upload demo (kv payloads + document_strict metadata).
  resources :stored_files, only: %i[index show create destroy] do
    get :download, on: :member
  end

  # Timeseries engine demo (Metric model -> metrics collection). A fleet
  # host's name is the id. A dot stays in the id: no format suffix.
  resources :metrics, only: %i[index show new create], constraints: { id: %r{[^/]+} } do
    collection do
      get :live   # realtime JSON feed: samples sys.* gauges + returns series
      get :gauges # the live charts that poll it
      get :hourly # the continuous aggregate beside the raw scan
      post :refresh_hourly
    end
  end

  # Columnar engine demo (PageView model -> page_views collection). A page
  # path is the rest of the URL: /page_views/paths/docs shows /docs, and
  # /page_views/paths shows /.
  resources :page_views, only: %i[index new create]
  get "page_views/paths(/*id)", to: "page_views#show", as: :page_view_page, format: false

  # Array engine demo (ElevationGrid model -> elevation array). A lat row is
  # the id. A dot stays in the id: no format suffix.
  resources :elevation_grids, only: %i[index show new create], constraints: { id: %r{[^/]+} } do
    collection do
      delete :cell, action: :destroy # a cell has no id: lon and lat are params
    end
  end

  # Change stream demo: each order write is one event, and three consumer
  # groups (FeedStation) each receive every event.
  resource :order_feed, only: %i[show create] do
    member do
      get   :live    # HTML partial for the page's 2 s poll
      post  :rush
      patch :advance
      post  :station # params: station, step (process, crash, replay)
    end
  end
  get "order_feed/orders/:id", to: "order_feeds#order", as: :order_feed_order, constraints: { id: %r{[^/]+} }

  # Vector engine demo (Embedding model -> embeddings collection + vector index).
  resources :embeddings, only: %i[index show new create] do
    collection do
      get :search
      get :hybrid # BM25 + vector ranks fused with rrf_score
      get :graphrag # GRAPH RAG FUSION: vector seeds, citation walk, BM25 leg
    end
  end

  # Sparse vector demo (SparseDoc model -> sparse_docs collection).
  resources :sparse_docs, only: %i[index show new create destroy]

  # CRDT collection demo (CrdtNote model -> crdt_notes collection).
  resources :crdt_notes, only: %i[index show new create update destroy]
end
