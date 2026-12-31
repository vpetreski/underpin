# frozen_string_literal: true

# The cookie is as strict as the connection: production is https unless ASSUME_SSL=0 says that this is a try at home.
Rails.application.config.session_store :cookie_store, key: "_underpin", same_site: :lax, httponly: true, secure: Rails.application.config.force_ssl
