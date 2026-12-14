# care_passkeys_fe MFE (module-federation remote) for the throwaway
# care-passkey stack. Built for /plugs/care_passkeys_fe/ — the same path the
# Ingress routes to this pod — so remoteEntry/chunks/CSS resolve there (the
# plug turns off modulePreload, whose root-absolute /assets/ URLs would hit
# care_fe instead); its
# translations (public/locale/en.json) land at
# /plugs/care_passkeys_fe/locale/en.json, which the plug_config `localPath`
# points care_fe at.
#   just care-passkey-plug-fe-image [ref]
FROM node:22-bookworm-slim AS build
ARG CARE_PASSKEYS_FE_REF=main
ADD https://github.com/jesbinjoseph/care_passkeys_fe.git#${CARE_PASSKEYS_FE_REF} /src
WORKDIR /src
# --ignore-scripts keeps the `@playwright/test` devDependency (e2e only) from
# doing anything at install time. Stays on the repo's pinned Vite 6: the
# README warns Vite 8 (Rolldown) breaks the federation plugin's CSS injection.
RUN npm ci --ignore-scripts && npx tsc -b && npx vite build --base=/plugs/care_passkeys_fe/

FROM nginx:stable-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html/plugs/care_passkeys_fe
