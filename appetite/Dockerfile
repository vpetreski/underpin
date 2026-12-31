# One image for both homes. Kubernetes starts it as it is. Lambda starts it with the command
#   bundle exec aws_lambda_ric lambda.Appetite::Lambda.call
FROM ruby:4.1-trixie AS gems
WORKDIR /var/task
COPY Gemfile Gemfile.lock ./
RUN bundle config set --local frozen true \
 && bundle config set --local without test \
 && bundle install --jobs 4

FROM gems AS test
RUN bundle config unset --local without && bundle install --jobs 4

FROM ruby:4.1-slim-trixie AS service
WORKDIR /var/task
ENV _HANDLER=lambda.Appetite::Lambda.call
COPY --from=gems /usr/local/bundle /usr/local/bundle
COPY Gemfile Gemfile.lock config.ru puma.rb lambda.rb ./
COPY lib lib
COPY rulebooks/*.json rulebooks/
RUN useradd --system --uid 10001 --no-create-home appetite
USER 10001
EXPOSE 8080
CMD ["bundle", "exec", "puma", "--config", "puma.rb", "config.ru"]
