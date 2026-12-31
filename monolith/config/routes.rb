# frozen_string_literal: true

Rails.application.routes.draw do
  get "up", to: "health#show"
  get "healthz", to: "health#live"
  get "readyz", to: "health#show"
  post "oauth/token", to: "token_exchanges#create"

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      post "submissions", to: "submissions#create"
      get "submissions/:id", to: "submissions#show"
      post "submissions/:id/get_quotes", to: "submissions#get_quotes"
      get "submissions/:id/quotes", to: "submissions#quotes"
      post "bind", to: "policies#bind"
      get "policies/:id", to: "policies#show"
    end

    namespace :v2 do
      post "applications", to: "applications#create"
      get "applications/:id", to: "applications#show"
      patch "applications/:id", to: "applications#update"
      get "applications/:id/appetite", to: "quotes#appetite"
      post "applications/:id/quotes", to: "quotes#create"
      get "applications/:id/quotes", to: "quotes#index"
      get "quotes/:id", to: "quotes#show"
      post "quotes/:id/bind", to: "policies#create"
      get "policies/:id", to: "policies#show"
    end
  end

  scope module: :web do
    root "applications#index"
    get "sign_in", to: "sessions#new"
    post "sign_in", to: "sessions#create"
    delete "sign_out", to: "sessions#destroy"
    post "session/token", to: "api_tokens#create"
    get "applications/:id", to: "applications#show", as: :application
    post "applications/:id/quotes", to: "applications#quotes", as: :application_quotes
    get "rulebooks/:id", to: "rule_changes#show", as: :rule_change
    post "rulebooks/:id/approval", to: "rule_changes#approve", as: :rule_change_approval
    get "quotes/:id/confirmation", to: "binds#new", as: :quote_confirmation
    post "quotes/:id/bind", to: "binds#create", as: :quote_bind
  end
end
