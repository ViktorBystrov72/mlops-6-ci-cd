FROM docker:27-cli

RUN apk add --no-cache git curl rsync bash

COPY scripts/init-gitlab.sh /init-gitlab.sh
RUN chmod +x /init-gitlab.sh

ENTRYPOINT ["/bin/sh", "/init-gitlab.sh"]
