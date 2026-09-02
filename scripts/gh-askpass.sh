#!/bin/sh

GH_PUSH_USER="${GH_PUSH_USER:-audreyjs}"

case "$1" in
  Username*)
    printf '%s\n' "$GH_PUSH_USER"
    ;;
  Password*)
    gh auth token --user "$GH_PUSH_USER"
    ;;
  *)
    exit 1
    ;;
esac
