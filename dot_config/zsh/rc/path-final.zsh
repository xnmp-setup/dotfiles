export PATH="$PATH:/snap/bin"

# Collapse duplicate PATH entries (keeps first occurrence of each). -U = keep-unique.
typeset -gU path PATH
