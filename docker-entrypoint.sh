#!/bin/sh
set -eu

bin/metadata eval "Metadata.Release.migrate()"
exec bin/metadata start
