Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  require 'sidekiq/web'
  constraints SidekiqAdminConstraint do
    mount Sidekiq::Web => '/sidekiq'
  end

  # Defines the root path route ("/")
  root 'main#index'

  # Only public reading routes: creating and editing content is done in the
  # admin namespace, visitors never mutate anything.
  resources :artists, only: [:show]
  resources :releases, only: [:show] do
    member do
      get :download
    end
  end
  get 'blog', to: 'blog#index', as: 'blog'
  get 'blog/:id', to: 'blog#show', as: 'blog_post'
  resources :tracks, only: [:show]

  get :admin, to: 'admin#index'

  namespace :admin do
    resource :about, only: [:show]
    resource :logs, only: [:show] do
      get :download
      delete :clear_audit
      delete :clear_file
    end
    resource :system, only: %i[show update]
    resource :two_factor, only: %i[new create destroy], controller: 'two_factors'
    resource :library, only: %i[show update]
    resource :themes, only: %i[show update destroy]
    resources :artists
    resources :releases do
      collection do
        get :new_upload
        post :upload
        post :bulk_update
      end
      member do
        post :add_tracks
        post :bulk_update_tracks
      end
    end
    resources :posts, only: %i[index new create edit update destroy]
    resource :stats, only: [:show] do
      post :export
      get 'export/status', action: :export_status, as: :export_status
      get 'export/:id/download', action: :export_download, as: :export_download
    end
    resources :uploads, only: [:create]
  end

  post :sessions, to: 'sessions#create'
  get :sign_in, to: 'sessions#new', as: 'sign_in'
  delete :sign_out, to: 'sessions#destroy', as: 'sign_out'

  # Optional TOTP challenge after the password step. Public by design: the
  # admin is not signed in until this succeeds.
  get :two_factor, to: 'two_factor#new', as: 'two_factor'
  post :two_factor, to: 'two_factor#create'
  delete :two_factor, to: 'two_factor#destroy'

  # First-run setup: shown instead of the login form until the admin account
  # has a password. See Auth.configured?.
  get :setup, to: 'setups#new', as: 'setup'
  post :setup, to: 'setups#create'

  # Error pages, rendered by config.exceptions_app through the normal stack
  # (site layout, header, footer) instead of the static public/*.html files.
  match '/404', to: 'errors#not_found', via: :all
  match '/500', to: 'errors#internal_error', via: :all

  # Player routes
  get 'player/next_track', to: 'player#next_track'
  get 'player/previous_track', to: 'player#previous_track'
  get 'player/:id', to: 'player#show'
end
