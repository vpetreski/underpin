# Built from the root of the repository: docker build -f agents/Dockerfile .
FROM ruby:4.1-trixie
ARG WITHOUT="test"
ENV BUNDLE_WITHOUT=$WITHOUT BUNDLE_FROZEN=1 BUNDLE_PATH=/usr/local/bundle
RUN useradd --create-home --uid 10001 app
WORKDIR /app/agents
COPY agents/Gemfile agents/Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3 && rm -rf /usr/local/bundle/cache
# The fields of an application are described there, once.
COPY monolith/openapi/v2.yaml /app/monolith/openapi/v2.yaml
COPY agents /app/agents
USER app
EXPOSE 7580
CMD ["bundle", "exec", "puma", "--config", "puma.rb"]
