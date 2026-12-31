# The real appetite image with one thing wrong each. `grep` makes the build fail when the mistake no longer fits the code.
ARG APPETITE
FROM ${APPETITE} AS slow
COPY slow.ru config.ru

# Somebody deployed another evaluator. It answers fast, it holds every rulebook, and at each limit it is wrong.
FROM ${APPETITE} AS other
USER root
RUN sed -i 's/when :above then value > limit/when :above then value >= limit/' lib/appetite/evaluator.rb && grep -q 'when :above then value >= limit' lib/appetite/evaluator.rb
USER 10001

# One dollar in one rule: quillhaven looks at a payroll from 750,000 on, not from 750,001.
FROM ${APPETITE} AS dollar
USER root
RUN grep -q 750000 rulebooks/v01.json && sed -i 's/750000/749999/' rulebooks/v01.json
USER 10001
