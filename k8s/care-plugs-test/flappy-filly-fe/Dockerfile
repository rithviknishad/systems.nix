# care_flappy_filly MFE (module-federation remote) for the throwaway
# care-plugs-test stack. Built for /plugs/care_flappy_filly/ — the same path
# the Ingress routes to this pod — so remoteEntry/chunks resolve there (its
# images/assets resolve against import.meta.url, so they follow along).
#   just care-plugs-test-images
FROM node:22-bookworm-slim AS build
ARG CARE_FLAPPY_FILLY_REF=main
ADD https://github.com/rithviknishad/care_flappy_filly.git#${CARE_FLAPPY_FILLY_REF} /src
WORKDIR /src
# --ignore-scripts also keeps the `playwright` devDependency (only used by the
# sprite generator) from doing anything at install time.
RUN npm ci --ignore-scripts && npx tsc -b && npx vite build --base=/plugs/care_flappy_filly/

FROM nginx:stable-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html/plugs/care_flappy_filly
