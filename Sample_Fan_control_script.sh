#!/bin/bash

# TrueNAS CPU Fan Controller
# Uses CPU package temperature and controls PWM fan speed via API


# -----------------------------
# Configuration
# -----------------------------

API_URL="http://X.X.X.X/api/all"
API_KEY="ARandomAPIkeyforthesakeofgithubshowcase"

CHECK_INTERVAL=10

HISTORY_SIZE=6        # 6 samples x 10 seconds = 60 second average

MIN_SPEED=25
MAX_SPEED=80

CURRENT_SPEED=25
FIRST_RUN=true

TEMP_HISTORY=()


# -----------------------------
# Get CPU temperature
# -----------------------------

get_temp() {

    sensors | awk '
        /Package id 0:/ {
            gsub(/[+°C]/,"",$4)
            print int($4)
            exit
        }'
}


# -----------------------------
# Calculate average temperature
# -----------------------------

average_temp() {

    local sum=0

    for t in "${TEMP_HISTORY[@]}"; do
        sum=$((sum+t))
    done

    echo $((sum / ${#TEMP_HISTORY[@]}))
}


# -----------------------------
# Smooth fan curve
#
#  <=52C  : 25%
#  55C    : 31%
#  60C    : 41%
#  65C    : 51%
#  70C    : 80%
#
# -----------------------------

fan_curve() {

    local temp=$1

    if (( temp <= 52 )); then

        echo 25

    elif (( temp <= 55 )); then

        echo $((25 + (temp-52)*2))

    elif (( temp <= 60 )); then

        echo $((31 + (temp-55)*2))

    elif (( temp <= 65 )); then

        echo $((41 + (temp-60)*2))

    elif (( temp <= 70 )); then

        echo $((51 + (temp-65)*29/5))

    else

        echo 80

    fi
}

# -----------------------------
# Limit fan speed changes
# -----------------------------

limit_change() {

    local target=$1
    local current=$2


    # Fan increasing
    if (( target > current )); then

        if (( target > current + 5 )); then
            echo $((current+5))
        else
            echo "$target"
        fi


    # Fan decreasing
    elif (( target < current )); then

        if (( target < current - 3 )); then
            echo $((current-3))
        else
            echo "$target"
        fi


    else

        echo "$current"

    fi
}


# -----------------------------
# Send fan command
# -----------------------------

set_fan() {

    local speed=$1
    local response

    response=$(curl -sS --fail --max-time 5 \
        --get \
        --data-urlencode "value=${speed}" \
        --data-urlencode "key=${API_KEY}" \
        "$API_URL")

    if [[ $? -ne 0 ]]; then
        echo "ERROR: Failed to communicate with fan controller"
        return 1
    fi

    if [[ "$response" != "OK" ]]; then
        echo "ERROR: Unexpected API response: $response"
        return 1
    fi

    return 0
}

# -----------------------------
# Main loop
# -----------------------------

echo "TrueNAS fan controller started"


while true
do

    TEMP=$(get_temp)


    if [[ -z "$TEMP" ]]; then

        echo "Unable to read CPU temperature"

        sleep "$CHECK_INTERVAL"

        continue

    fi


    # Add temperature sample

    TEMP_HISTORY+=("$TEMP")


    # Keep only last N samples

    if (( ${#TEMP_HISTORY[@]} > HISTORY_SIZE )); then

        TEMP_HISTORY=("${TEMP_HISTORY[@]:1}")

    fi


    AVG_TEMP=$(average_temp)


    TARGET_SPEED=$(fan_curve "$AVG_TEMP")


    NEW_SPEED=$(limit_change "$TARGET_SPEED" "$CURRENT_SPEED")


    if (( NEW_SPEED != CURRENT_SPEED )) || [[ "$FIRST_RUN" == "true" ]]; then

        echo "$(date '+%F %T') CPU:${TEMP}C AVG:${AVG_TEMP}C FAN:${NEW_SPEED}%"

        if set_fan "$NEW_SPEED"; then

                CURRENT_SPEED=$NEW_SPEED
                FIRST_RUN=false
                echo "$(date '+%F %T') ESP32 acknowledged fan speed: ${NEW_SPEED}%"
        else

                echo "WARNING: Fan speed was not updated"

        fi

    else

        echo "$(date '+%F %T') CPU:${TEMP}C AVG:${AVG_TEMP}C FAN:${CURRENT_SPEED}%"

    fi


    sleep "$CHECK_INTERVAL"

done
