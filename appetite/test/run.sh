#!/bin/bash
# The fast tests of the appetite core and service, each file in its own process, all at the same time.
# Everything runs in a container with the locked gems. The files are copied in; nothing is mounted.
set -euo pipefail
cd "$(dirname "$0")/../.."
image=${IMAGE:-underpin-appetite-test}
docker build --quiet --target test --tag "$image" appetite >/dev/null
COPYFILE_DISABLE=1 tar --exclude Dockerfile -cf - appetite monolith/packs/appetite test/appetite |
  docker run --rm --interactive --name "underpin-appetite-test-$$" --network none \
    --env APPLICANTS --env APPLICANTS_PER_VERSION --env APPLICANT_SEED "$image" sh -c '
      mkdir /repo && cd /repo && tar xf - 2>/dev/null
      ls appetite/test/*_test.rb monolith/packs/appetite/test/*_test.rb test/appetite/*_test.rb |
        BUNDLE_GEMFILE=/repo/appetite/Gemfile xargs -P 8 -I{} sh -c "bundle exec ruby -w {} > /tmp/\$(basename {}).out 2>&1; code=\$?
          echo \"== {}\"; grep -v \"^\$\" /tmp/\$(basename {}).out; exit \$code"'
