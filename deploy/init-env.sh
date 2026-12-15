#!/bin/sh
set -eu
umask 077
if [ -e .env ] || [ -L .env ]; then
  printf '%s\n' 'An .env path already exists. Review it before starting the workspace.' >&2
  exit 1
fi
owner=$(openssl rand -hex 32)
claw=$(openssl rand -hex 32)
hermes=$(openssl rand -hex 32)
set -C
printf 'SAT_OWNER_TOKEN=%s\nOPENCLAW_GATEWAY_TOKEN=%s\nHERMES_API_KEY=%s\nOPENAI_API_KEY=\n' \
  "$owner" "$claw" "$hermes" > .env
printf '%s\n' 'Created .env. Set OPENAI_API_KEY in it before starting the workspace.'
