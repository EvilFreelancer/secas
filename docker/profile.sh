# SECS toolbox environment, sourced by every POSIX login shell in the container.
#
# Paths only. Everything here is a convenience, nothing is policy.

export WORDLISTS=/opt/wordlists
export PATH="/home/analyst/.local/bin:/opt/wordlists:$PATH"

# Metasploit state stays in the operator's home, under the mounted volume.
export MSF_DATABASE_CONFIG="/home/analyst/.msf4/database.yml"

# Keep apt and pip output readable when piped into an evidence file.
export PYTHONUNBUFFERED=1

secs_banner() {
    printf 'SECS toolbox: evidence in /secs/engagements/<target>/, wordlists in %s\n' "$WORDLISTS"
}
