#!/usr/bin/env bash
lines() { # lines <name> [<file>]: every value on lines "<name>: ..." (a "- " or "* " bullet allowed)
	sed -n "s/^[[:space:]]*[-*]\{0,1\}[[:space:]]*$1:[[:space:]]*//p" ${2+"$2"} | tr -d '`\r'
}
