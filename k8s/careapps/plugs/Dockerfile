# careapps: one nginx image serving every frontend-only CARE plug
# (module-federation remote) at
#   https://careapps.rithviknishad.dev/plugs/<federation name>/
# for CARE deployments anywhere to load cross-origin via plug_config.
#   just careapps-image
#
# One build stage per plug: BuildKit builds them in parallel and caches each
# on its own commit, so a new commit on one branch rebuilds only that plug.
# The recipe passes commit SHAs (resolved from the branches) so the build log
# and image labels record exactly what is served; the defaults just make a
# bare `docker build` work.
#
# Each plug is built with its OWN `npm run build` and NO --base. That output
# is fully relative to remoteEntry.js (chunks import "./x.js"; the CSS
# injector resolves against import.meta.url), so it works under any mount
# path and from any host origin. An absolute --base=/plugs/<name>/ also works
# but would have to track the Ingress path. `npm run guard` then fails the
# build if a chunk bundled its own React or the stylesheet leaked unscoped
# rules into CARE, rather than shipping a plug that breaks the host page.
# --ignore-scripts: nothing here needs install scripts (esbuild/oxide come as
# per-platform optional deps), and it keeps the Playwright devDependency inert.

FROM node:22-bookworm-slim AS node

FROM node AS care_dental_fe
ARG CARE_DENTAL_FE_REF=care-3.1
ADD https://github.com/rithviknishad/care_dental_fe.git#${CARE_DENTAL_FE_REF} /src
WORKDIR /src
RUN npm ci --ignore-scripts && npm run build && npm run guard

FROM node AS care_io_balance_fe
ARG CARE_IO_BALANCE_FE_REF=care-3.1
ADD https://github.com/rithviknishad/care_io_balance_fe.git#${CARE_IO_BALANCE_FE_REF} /src
WORKDIR /src
RUN npm ci --ignore-scripts && npm run build && npm run guard

FROM node AS care_pressure_sore_fe
ARG CARE_PRESSURE_SORE_FE_REF=care-3.1
ADD https://github.com/rithviknishad/care_pressure_sore_fe.git#${CARE_PRESSURE_SORE_FE_REF} /src
WORKDIR /src
# Its build script regenerates src/lib/bodyPaths.json from the SVGs first.
RUN npm ci --ignore-scripts && npm run build && npm run guard

FROM nginx:stable-alpine
ARG CARE_DENTAL_FE_REF=care-3.1
ARG CARE_IO_BALANCE_FE_REF=care-3.1
ARG CARE_PRESSURE_SORE_FE_REF=care-3.1
LABEL dev.rithviknishad.careapps.care_dental_fe=${CARE_DENTAL_FE_REF} \
      dev.rithviknishad.careapps.care_io_balance_fe=${CARE_IO_BALANCE_FE_REF} \
      dev.rithviknishad.careapps.care_pressure_sore_fe=${CARE_PRESSURE_SORE_FE_REF}
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=care_dental_fe /src/dist /usr/share/nginx/html/plugs/care_dental_fe
COPY --from=care_io_balance_fe /src/dist /usr/share/nginx/html/plugs/care_io_balance_fe
COPY --from=care_pressure_sore_fe /src/dist /usr/share/nginx/html/plugs/care_pressure_sore_fe
