#!/bin/bash

# Ths script reads a single line of text from stdin and creates a formatted comment banner.

usage() {
    echo "Usage: $0 [width]"
    echo ""
    echo "Reads from stdin and creates a formatted comment banner."
    echo ""
    echo "Arguments:"
    echo "  [width] - Total line width, 1..10000 (default: 96)"
    echo "  -h      - Show this help message"
    echo ""
    echo "Comment Style Detection:"
    echo "  - Starts with '/' → uses '//' prefix"
    echo "  - Starts with '#' → uses '#' prefix" 
    echo "  - No prefix → defaults to '#'"
    echo ""
    echo "Examples:"
    echo "  echo \"navigation methods\" | $0 80"
    echo "  echo \"/navigation methods\" | $0 80"
    echo "  echo \"#python comment\" | $0 96"
    echo ""
    echo "  # From file:"
    echo "  echo \"some comment\" < input.txt | $0 96"
}

# Check for help flag
if [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
    usage
    exit 0
fi

# Check for too many arguments (but allow -h)
if [ "$#" -gt 1 ]; then
    usage
    exit 1
fi

total_width="${1-96}"  # Default to 96 if not provided

# Require a decimal width in a bounded range before using it in arithmetic.
if [[ ! "$total_width" =~ ^[0-9]+$ ]]; then
    echo "Error: Width must be a decimal integer between 1 and 10000"
    usage
    exit 1
fi
total_width="${total_width#"${total_width%%[!0]*}"}"
if [ -z "$total_width" ]; then
    total_width=0
fi
if [ "${#total_width}" -gt 5 ]; then
    echo "Error: Width must be a decimal integer between 1 and 10000"
    usage
    exit 1
fi
total_width=$((10#$total_width))
if (( total_width < 1 || total_width > 10000 )); then
    echo "Error: Width must be a decimal integer between 1 and 10000"
    usage
    exit 1
fi

# Read the comment line from stdin
read -r comment_line

# Determine comment prefix based on first character
first_char="${comment_line:0:1}"
trim_whitespace() {
    sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}
if [ "$first_char" = "/" ]; then
    comment_prefix="//"
    # Remove leading / and any following / plus = signs, then trim whitespace.
    text=$(printf '%s\n' "$comment_line" | sed 's|^/*||; s/[=]//g' | trim_whitespace)
elif [ "$first_char" = "#" ]; then
    comment_prefix="#"
    # Remove leading # plus = signs, then trim whitespace.
    text=$(printf '%s\n' "$comment_line" | sed 's|^#||; s/[=]//g' | trim_whitespace)
else
    comment_prefix="#"  # Default to # if missing
    # Just remove = signs and trim whitespace.
    text=$(printf '%s\n' "$comment_line" | sed 's/[=]//g' | trim_whitespace)
fi

# Convert to uppercase
text=$(printf '%s' "$text" | tr '[:lower:]' '[:upper:]')

if [ -z "$text" ]; then
    echo "Error: No text found after stripping comment prefix and ="
    exit 1
fi

# Calculate prefix length (including space after prefix)
prefix_len=$((${#comment_prefix} + 1))

# Minimum width calculation: prefix + space + 2= + 2spaces + text + 2spaces + 2=
min_width=$(( prefix_len + 2 + ${#text} + 2 + 2 ))
if (( total_width < min_width )); then
    echo "Error: Total width must be at least $min_width"
    usage
    exit 1
fi

# The part after "prefix " is (total_width - prefix_len)
part_width=$(( total_width - prefix_len ))
# The text with spaces: " $text "
spaced_text=" $text "
spaced_text_len=${#spaced_text}
equals_len=$(( (part_width - spaced_text_len) / 2 ))

# Generate left and right equals
left_equals=$(printf "=%.0s" $(seq 1 $equals_len))
right_equals=$(printf "=%.0s" $(seq 1 $(( part_width - spaced_text_len - equals_len )) ))

# Build the line
printf '%s\n' "${comment_prefix} ${left_equals}${spaced_text}${right_equals}"
