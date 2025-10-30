#!/usr/bin/env bash
# vm-family-skus.sh
# List Azure VM SKUs for a given family/series prefix in a region, or list the available series.
# Features:
#   - Default jq-mode rich formatting (GiB, joined zones, CSV export for size listings)
#   - --no-jq fallback using az --query + table (no CSV in this mode)
#   - --list-series  ➜ Two-column table of families and available sub-series in the region
#   - --list-series with -f FAMILY ➜ Restrict to that family only
#   - Dependency checks for az and jq (unless --no-jq)

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  vm-family-skus.sh -r <region> [options]

Required:
  -r  Azure region (e.g., eastus, westus3, japaneast)

Optional (modes):
  -f <family_prefix>   Filter by family or subfamily (e.g., D, E, Dasv5, Ebdsv5)
  --list-series|-L     List available VM series per family in the region. If -f is omitted,
                       prints a row for each family (D, DC, E, F, L, M, FX, etc.).

Optional (size listing):
  -c <csv_path>        CSV export (jq mode only)
  --no-jq|-N           Run without jq (table only; temp storage in MB; zones as lists)

Examples:
  # List all families and their sub-series in East US
  ./vm-family-skus.sh -r eastus --list-series

  # Only D family series in East US
  ./vm-family-skus.sh -r eastus -f D --list-series

  # Full size listing for D-family in East US (rich formatting + CSV)
  ./vm-family-skus.sh -r eastus -f D -c ./D-eastus.csv

  # Size listing without jq (table only)
  ./vm-family-skus.sh -r westus3 -f E --no-jq
EOF
}

# --- Parse args ---
REGION=""
FAMILY=""
CSV_OUT=""
NO_JQ="0"
LIST_SERIES="0"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -r) REGION="${2:-}"; shift 2 ;;
    -f) FAMILY="${2:-}"; shift 2 ;;
    -c) CSV_OUT="${2:-}"; shift 2 ;;
    --no-jq|-N) NO_JQ="1"; shift ;;
    --list-series|-L) LIST_SERIES="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

if [[ -z "$REGION" ]]; then
  echo "Error: -r <region> is required." >&2
  usage
  exit 2
fi

# --- Pre-flight checks ---
if ! command -v az >/dev/null 2>&1; then
  echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
  echo "Install: https://learn.microsoft.com/cli/azure/install-azure-cli" >&2
  exit 1
fi

# jq only required for jq-mode size listing; list-series can run w/out jq
if [[ "$NO_JQ" == "0" && "$LIST_SERIES" == "0" ]]; then
  if ! command -v jq >/dev/null 2>&1; then
    echo "Error: jq is not installed or not in PATH." >&2
    echo "Install jq (macOS: brew install jq | Debian/Ubuntu: apt-get install jq),"
    echo "or rerun with: --no-jq" >&2
    exit 1
  fi
fi

# Pretty table if 'column' exists
HAVE_COLUMN="0"
if command -v column >/dev/null 2>&1; then HAVE_COLUMN="1"; fi

# Helper: build Standard_ prefix for size listing filters if -f is used
STD_PREFIX=""
if [[ -n "$FAMILY" ]]; then
  STD_PREFIX="Standard_${FAMILY^^}"
fi

# --- Fetch once ---
BASE_JSON=$(az vm list-skus \
  --location "$REGION" \
  --resource-type "virtualMachines" \
  --all \
  --output json)

# =========================
# -- LIST SERIES MODE -----
# =========================
if [[ "$LIST_SERIES" == "1" ]]; then
  # Strategy:
  #   - Consider all names (or those starting with STD_PREFIX if -f provided)
  #   - Normalize each name to a "series token":
  #       1) strip "Standard_"
  #       2) remove only the SIZE DIGITS that follow the initial uppercase family run
  #          (preserve suffix like s/ds/as and the generation v5/v6)
  #          e.g., D32ads_v5 -> Dadsv5, D2s_v5 -> Dsv5, DC2as_v5 -> DCasv5
  #       3) remove underscores
  #   - Family key = leading A-Z run (D, DC, E, F, FX, L, M, etc.)
  #   - Group by family; unique + sort series per family; print rows

  if command -v jq >/dev/null 2>&1; then
    # jq path (fast)
    SERIES_ROWS=$(jq -r --arg stdprefix "$STD_PREFIX" '
      def names: [ .[]
        | select(.resourceType=="virtualMachines")
        | select($stdprefix=="" or (.name|startswith($stdprefix)))
        | .name
      ];

      def norm($n):
        # strip Standard_
        ($n | ltrimstr("Standard_")) as $s
        # remove digits that immediately follow the initial A-Z family (keep rest)
        | (if ($s|test("^[A-Z]+[0-9]+"))
           then ($s | capture("^(?<fam>[A-Z]+)[0-9]+(?<rest>.*)$") | "\(.fam)\(.rest)")
           else $s end)
        # remove underscores
        | gsub("_"; "");

      def family_of($t):
        ($t | capture("^(?<fam>[A-Z]+)"; "i").fam);

      names as $arr
      | $arr
      | map( norm(.) )                                  # series tokens like Dsv5, Dadsv5, DCasv5
      | map(select(. != null and . != ""))              # cleanup
      | unique
      | map({ token: ., family: family_of(.) })
      # Optional family filter when -f is specific (e.g., D)
      | map(select($stdprefix=="" or (.family | startswith(($stdprefix | ltrimstr("Standard_"))))))
      | group_by(.family)
      | sort_by(.[0].family)
      | map({
          family: .[0].family,
          series: ( [ .[].token ] | unique | sort | join(", ") )
        })
      | (["VM Series","Available Sub-series"]), (.[] | ["VM Series: " + .family, .series])
      | @tsv
    ' <<<"$BASE_JSON")

    if [[ -z "$SERIES_ROWS" ]]; then
      echo "No VM series found for region '$REGION'." >&2
      exit 3
    fi

    if [[ "$HAVE_COLUMN" == "1" ]]; then
      echo "$SERIES_ROWS" | column -t -s $'\t'
    else
      echo "$SERIES_ROWS"
    fi
    exit 0

  else
    # No-jq path (pure shell + sed/awk)
    # Get all (or filtered) names
    if [[ -n "$STD_PREFIX" ]]; then
      mapfile -t NAMES < <(az vm list-skus --location "$REGION" --resource-type virtualMachines --all \
        --query "[?starts_with(name, '$STD_PREFIX') && resourceType=='virtualMachines'].name" -o tsv)
    else
      mapfile -t NAMES < <(az vm list-skus --location "$REGION" --resource-type virtualMachines --all \
        --query "[?resourceType=='virtualMachines'].name" -o tsv)
    fi

    if [[ ${#NAMES[@]} -eq 0 ]]; then
      echo "No VM series found for region '$REGION'." >&2
      exit 3
    fi

    # Associative: family -> set (newline-delimited)
    declare -A FAMILY_SET

    for n in "${NAMES[@]}"; do
      s="${n#Standard_}"
      # Remove digits that follow the initial uppercase family (keep suffix + vX)
      token="$(printf '%s' "$s" | sed -E 's/^([A-Z]+)[0-9]+/\1/')"
      token="${token//_/}"                       # remove underscores
      fam="$(printf '%s' "$token" | sed -E 's/^([A-Z]+).*/\1/')"
      [[ -z "$fam" || -z "$token" ]] && continue

      # Optional restrict: if -f is present, ensure family startswith requested (e.g., D limits DC if wanted)
      if [[ -n "$FAMILY" ]]; then
        [[ ! "$fam" =~ ^${FAMILY^^} ]] && continue
      fi

      FAMILY_SET["$fam"]+="${token}"$'\n'
    done

    # Print header
    header=$'VM Series\tAvailable Sub-series'
    rows=()

    # Sort families
    mapfile -t FAMS < <(printf "%s\n" "${!FAMILY_SET[@]}" | sort)

    for fam in "${FAMS[@]}"; do
      series_csv="$(printf "%s" "${FAMILY_SET[$fam]}" | awk 'NF' | sort -u | paste -sd ", " -)"
      rows+=($"VM Series: $fam"$'\t'"${series_csv}")
    done

    {
      printf "%s\n" "$header"
      for r in "${rows[@]}"; do printf "%s\n" "$r"; done
    } | { if [[ "$HAVE_COLUMN" == "1" ]]; then column -t -s $'\t'; else cat; fi; }

    exit 0
  fi
fi

# ====================================
# --- SIZE LISTING (existing modes) ---
# ====================================
if [[ -z "$FAMILY" ]]; then
  echo "Error: size listing requires -f <family_prefix>. To discover series first, run: --list-series" >&2
  exit 2
fi

if [[ "$NO_JQ" == "1" ]]; then
  echo "Running in --no-jq mode: Temp storage shown in MB; zones shown as lists."
  echo "Tip: For richer formatting and CSV, omit --no-jq."
  az vm list-skus \
    --location "$REGION" \
    --resource-type "virtualMachines" \
    --all \
    --query "
      [?starts_with(name, '${STD_PREFIX}') && resourceType=='virtualMachines'] |
      sort_by(@, &name) |
      [].{
        Size: name,
        vCPU: to_string([].capabilities[?name=='vCPUs'].value | [0]),
        MemoryGB: to_string([].capabilities[?name=='MemoryGB'].value | [0]),
        TempDiskSizeInMB:
          to_string(([].capabilities[?name=='TempDiskSizeInMB'].value | [0])[0] ||
                    ([].capabilities[?name=='MaxResourceVolumeMB'].value | [0])[0]),
        MaxDataDisks: to_string([].capabilities[?name=='MaxDataDiskCount'].value | [0]),
        PremiumIO: ([].capabilities[?name=='PremiumIO'].value | [0])[0],
        EphemeralOS: ([].capabilities[?name=='EphemeralOSDiskSupported'].value | [0])[0],
        AccelNet: ([].capabilities[?name=='AcceleratedNetworkingEnabled'].value | [0])[0],
        Zones: [].locationInfo[].zones
      }
    " \
    --output table

  if [[ -n "$CSV_OUT" ]]; then
    echo
    echo "Note: CSV export is only available in jq mode. Re-run without --no-jq (and ensure jq is installed), e.g.:"
    echo "  ./vm-family-skus.sh -r $REGION -f $FAMILY -c $CSV_OUT"
  fi
  exit 0
fi

# jq-mode size listing with CSV support
JQ_FILTER=$(cat <<'JQ'
  def cap($n): (.capabilities[]? | select(.name==$n) | .value) // empty;
  def temp_gib: ((cap("TempDiskSizeInMB") // cap("MaxResourceVolumeMB") // "0") | tonumber | (. / 1024));
  def zones_str: (((.locationInfo // []) | map(.zones // []) | add | unique) // [] | join("|"));

  map(select(.resourceType=="virtualMachines" and (.name|startswith($stdprefix))))
  | sort_by(.name)
  | map({
      Size: .name,
      vCPU: (cap("vCPUs") // "0"),
      MemoryGiB: (cap("MemoryGB") // "0"),
      TempStorageGiB: (temp_gib | tostring),
      MaxDataDisks: (cap("MaxDataDiskCount") // "0"),
      PremiumIO: (cap("PremiumIO") // ""),
      EphemeralOS: (cap("EphemeralOSDiskSupported") // ""),
      AccelNet: (cap("AcceleratedNetworkingEnabled") // ""),
      Zones: (zones_str)
    })
JQ
)

ROWS=$(jq --arg stdprefix "$STD_PREFIX" -r "$JQ_FILTER" <<<"$BASE_JSON")

if [[ -z "$ROWS" || "$ROWS" == "null" ]]; then
  echo "No VM sizes matched family prefix '$FAMILY' in region '$REGION'." >&2
  exit 3
fi

TSV=$(
  jq -r '
    (["Size","vCPU","MemoryGiB","TempStorageGiB","MaxDataDisks","PremiumIO","EphemeralOS","AccelNet","Zones"]),
    (.[] | [.Size,.vCPU,.MemoryGiB,.TempStorageGiB,.MaxDataDisks,.PremiumIO,.EphemeralOS,.AccelNet,.Zones])
    | @tsv
  ' <<<"$ROWS"
)

if [[ "$HAVE_COLUMN" == "1" ]]; then
  echo "$TSV" | column -t -s $'\t'
else
  echo "$TSV"
fi

if [[ -n "$CSV_OUT" ]]; then
  jq -r '
    (["Size","vCPU","MemoryGiB","TempStorageGiB","MaxDataDisks","PremiumIO","EphemeralOS","AccelNet","Zones"]),
    (.[] | [.Size,.vCPU,.MemoryGiB,.TempStorageGiB,.MaxDataDisks,.PremiumIO,.EphemeralOS,.AccelNet,.Zones])
    | @csv
  ' <<<"$ROWS" > "$CSV_OUT"
  echo
  echo "CSV exported to: $CSV_OUT"
fi

echo
echo "Tip: To bypass jq formatting next time, run with: --no-jq"
``