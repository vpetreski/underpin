# Built from the root of the repository: docker build -f monolith/Dockerfile .
FROM ruby:4.1-trixie
ARG WITHOUT="development:test"
ENV BUNDLE_WITHOUT=$WITHOUT BUNDLE_FROZEN=1 BUNDLE_PATH=/usr/local/bundle
RUN useradd --create-home --uid 10001 app
WORKDIR /app/monolith
COPY monolith/Gemfile monolith/Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3 && rm -rf /usr/local/bundle/cache
COPY . /app
RUN mkdir -p tmp log && chown -R app:app tmp log
USER app
# `rails server` listens on 3000 unless it finds a port here; it does not read the one in config/puma.rb.
ENV PORT=7501
EXPOSE 7501
CMD ["bin/rails", "server", "-b", "0.0.0.0"]
