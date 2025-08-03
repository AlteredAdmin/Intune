# Script:    Check-DeviceEnrollmentDate.ps1
# Purpose:   Retrieve the earliest FirstScheduleTimestamp for DeviceEnroller
#            registrations and log all operations. Also cleans up old logs.
#            Used to Determin enrollment for Deployment of software.
# Author:    AleredAdmin
# Date:      2025-06-19

# Create log folder if needed
$logRoot = "$env:SystemDrive\AleredAdmin_Scripts\logs"
if (!(Test-Path $logRoot)) {
    New-Item -Path $logRoot -ItemType Directory -Force
}

# Build log file path with timestamp
$timeStamp   = Get-Date -Format "yyyyMMdd_HHmmss"
$logFilePath = Join-Path $logRoot "ABR-ARR$timeStamp.log"

# Function to write a message to both console and log
function Write-Log {
    param (
        [string]$Message,
        [string]$Level = "INFO"
    )
    $entry = "{0} [{1}] {2}" -f (Get-Date -Format o), $Level, $Message
    # write to console
    Write-Output $entry
    # append to log file
    $entry | Out-File -FilePath $logFilePath -Append
}

# Function to convert the raw byte array into a DateTime
function Convert-Timestamp {
    param (
        [byte[]]$byteArray
    )
    # Reverse to little-endian for DateTime ctor
    [array]::Reverse($byteArray)
    # Helper to combine two bytes into uint32
    $toUInt = { param($a,$b) [uint32]("0x"+("{0:X2}{1:X2}" -f $a,$b)) }

    try {
        $year   = & $toUInt $byteArray[14] $byteArray[15]
        $month  = & $toUInt $byteArray[12] $byteArray[13]
        $day    = & $toUInt $byteArray[8]  $byteArray[9]
        $hour   = & $toUInt $byteArray[6]  $byteArray[7]
        $minute = & $toUInt $byteArray[4]  $byteArray[5]
        $second = & $toUInt $byteArray[2]  $byteArray[3]

        return [DateTime]::new($year, $month, $day, $hour, $minute, $second)
    }
    catch {
        throw "Failed to parse timestamp bytes: $_"
    }
}

# Function to delete log files older than a given number of days
function Remove-OldLogFiles {
    param (
        [string]$LogPath,
        [int]$DaysToKeep = 30
    )
    $cutoff = (Get-Date).AddDays(-$DaysToKeep)
    Get-ChildItem -Path $LogPath -Filter '*.log' -File |
        Where-Object { $_.LastWriteTime -lt $cutoff } |
        ForEach-Object {
            Write-Log "Deleting old log file: $($_.FullName)" "INFO"
            try {
                Remove-Item $_.FullName -Force -ErrorAction Stop
            }
            catch {
                Write-Log "Failed to delete $($_.FullName): $_" "WARN"
            }
        }
}

# Main
try {
    # Clean up any logs older than 30 days
    Remove-OldLogFiles -LogPath $logRoot -DaysToKeep 30

    Write-Log "Starting registry lookup for DeviceEnroller entries."

    # Find all matching Enrollment keys
    $regItems = Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Enrollments" -Recurse |
                Where-Object { $_.PSChildName -like 'DeviceEnroller*' }

    if ($regItems.Count -eq 0) {
        Write-Log "No DeviceEnroller keys found." "WARN"
        return
    }

    Write-Log "Found $($regItems.Count) DeviceEnroller keys."

    $timestamps = @()
    foreach ($item in $regItems) {
        try {
            $raw = Get-ItemPropertyValue -Path $item.PSPath -Name "FirstScheduleTimestamp" -ErrorAction Stop
            $dt  = Convert-Timestamp -byteArray $raw
            Write-Log "Parsed timestamp from '$($item.PSChildName)' = $dt"
            $timestamps += $dt
        }
        catch {
            Write-Log "Error reading/parsing FirstScheduleTimestamp for '$($item.PSChildName)': $_" "ERROR"
        }
    }

    if ($timestamps.Count -eq 0) {
        Write-Log "No valid timestamps parsed. Exiting." "ERROR"
        return
    }

    # Pick the earliest date
    $earliest = $timestamps | Sort-Object | Select-Object -First 1
    Write-Log "Earliest enrollment date determined: $earliest"

    # Output for Intune Additional Requirement Rules (DateTime)
    $DeviceEnrollmentDate = $earliest
    Write-Log "DeviceEnrollmentDate set to: $DeviceEnrollmentDate"

    Write-Log "Script completed successfully." "INFO"
    # Return the date object
    $DeviceEnrollmentDate
}
catch {
    Write-Log "Unhandled exception: $_" "FATAL"
    throw
}
