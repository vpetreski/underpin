# Stands in for both images until they exist: the same addresses and commands, no rules inside.
FROM python:3.14-alpine@sha256:9d944bbbe74e157fd2489f44c5217fdf29c5edde90a11f1a99626570ae0ce193
ARG VERSION=v1
ENV VERSION=$VERSION PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY app.py ./
COPY --chmod=755 bin/ bin/
RUN ln -s /app/bin/aws_lambda_ric /usr/local/bin/aws_lambda_ric
USER 1000
CMD ["python", "/app/app.py", "serve"]
