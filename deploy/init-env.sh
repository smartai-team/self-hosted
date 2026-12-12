#!/bin/sh
set -eu
umask 077
owner=$(openssl rand -hex 32)
claw=$(openssl rand -hex 32)
hermes=$(openssl rand -hex 32)
set -C
{
  printf 'SAT_OWNER_TOKEN=%s\n' "$owner"
  printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "$claw"
  printf 'HERMES_API_KEY=%s\n' "$hermes"
  printf 'OPENAI_API_KEY=\n'
} > .env
printf '%s\n' 'Created .env. Set OPENAI_API_KEY in it before starting the workspace.'
