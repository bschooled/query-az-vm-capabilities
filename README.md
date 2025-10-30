# Azure VM SKU Query Tool

A bash script to list Azure VM SKUs for a given family/series prefix in a region, or list available VM series.

## Features

- **Rich formatting** with jq (GiB units, joined zones, CSV export)
- **Fallback mode** using `az --query` + table (when jq unavailable)
- **Series listing** to discover available VM families and sub-series in a region
- **CSV export** for further analysis
- **Dependency checks** for Azure CLI and jq

## Prerequisites

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (`az`)
- `jq` (optional, but recommended for rich formatting)
- `column` (optional, for better table formatting)

## Usage

```bash
./vm-family-skus.sh -r <region> [options]
```

### Required
- `-r` Azure region (e.g., `eastus`, `westus3`, `japaneast`)

### Optional (modes)
- `-f <family_prefix>` Filter by family or subfamily (e.g., `D`, `E`, `Dasv5`, `Ebdsv5`)
- `--list-series|-L` List available VM series per family in the region

### Optional (size listing)
- `-c <csv_path>` CSV export (jq mode only)
- `--no-jq|-N` Run without jq (table only; temp storage in MB; zones as lists)

## Examples

### 1. List All VM Families and Series

```bash
./vm-family-skus.sh -r eastus --list-series
```

**Example output:**
```
VM Series  Available Sub-series
VM Series: D    Dadsv5, Dalsv5, Dasv4, Dasv5, Ddsv4, Ddsv5, Dsv2, Dsv3, Dsv4, Dsv5, Dv2, Dv3, Dv4, Dv5
VM Series: DC   DCadsv5, DCasv5, DCdsv2, DCdsv3, DCsv2, DCsv3
VM Series: E    Eadsv5, Ealsv5, Easv4, Easv5, Ebdsv5, Ebsv5, Edsv4, Edsv5, Esv3, Esv4, Esv5, Ev3, Ev4, Ev5
VM Series: F    Fsv2
VM Series: L    Lsv2, Lsv3
VM Series: M    Mdsv2, Msv2
```

### 2. List Series for Specific Family

```bash
./vm-family-skus.sh -r eastus -f D --list-series
```

**Example output:**
```
VM Series  Available Sub-series
VM Series: D    Dadsv5, Dalsv5, Dasv4, Dasv5, Ddsv4, Ddsv5, Dsv2, Dsv3, Dsv4, Dsv5, Dv2, Dv3, Dv4, Dv5
```

### 3. Full Size Listing (Rich Format)

```bash
./vm-family-skus.sh -r eastus -f Dsv5
```

**Example output:**
```
Size              vCPU  MemoryGiB  TempStorageGiB  MaxDataDisks  PremiumIO  EphemeralOS  AccelNet  Zones
Standard_D2s_v5   2     8          0               4             True       True         True      1|2|3
Standard_D4s_v5   4     16         0               8             True       True         True      1|2|3
Standard_D8s_v5   8     32         0               16            True       True         True      1|2|3
Standard_D16s_v5  16    64         0               32            True       True         True      1|2|3
Standard_D32s_v5  32    128        0               32            True       True         True      1|2|3
Standard_D48s_v5  48    192        0               32            True       True         True      1|2|3
Standard_D64s_v5  64    256        0               32            True       True         True      1|2|3
Standard_D96s_v5  96    384        0               32            True       True         True      1|2|3
```

### 4. Export to CSV

```bash
./vm-family-skus.sh -r eastus -f Dsv5 -c ./dsv5-eastus.csv
```

**Example output:**
```
Size              vCPU  MemoryGiB  TempStorageGiB  MaxDataDisks  PremiumIO  EphemeralOS  AccelNet  Zones
Standard_D2s_v5   2     8          0               4             True       True         True      1|2|3
Standard_D4s_v5   4     16         0               8             True       True         True      1|2|3
[... table continues ...]

CSV exported to: ./dsv5-eastus.csv
```

### 5. Fallback Mode (No jq)

```bash
./vm-family-skus.sh -r eastus -f E --no-jq
```

**Example output:**
```
Running in --no-jq mode: Temp storage shown in MB; zones shown as lists.
Tip: For richer formatting and CSV, omit --no-jq.

Size               VCpu  MemoryGB  TempDiskSizeInMB  MaxDataDisks  PremiumIO  EphemeralOS  AccelNet  Zones
Standard_E2s_v5    2     16        0                 4             True       True         True      ["1","2","3"]
Standard_E4s_v5    4     32        0                 8             True       True         True      ["1","2","3"]
Standard_E8s_v5    8     64        0                 16            True       True         True      ["1","2","3"]
[... table continues ...]
```

## Output Format

### Rich Mode (with jq)
- **Memory**: Shown in GiB (Gibibytes)
- **Temp Storage**: Converted from MB to GiB and rounded
- **Zones**: Pipe-separated (e.g., `1|2|3`)
- **CSV Export**: Available

### Fallback Mode (--no-jq)
- **Memory**: Shown in GB (Gigabytes)
- **Temp Storage**: Shown in MB (Megabytes)
- **Zones**: JSON array format (e.g., `["1","2","3"]`)
- **CSV Export**: Not available

## Common VM Families

| Family | Description |
|--------|-------------|
| **D** | General purpose, balanced CPU-to-memory ratio |
| **E** | Memory-optimized, high memory-to-CPU ratio |
| **F** | Compute-optimized, high CPU-to-memory ratio |
| **L** | Storage optimized, high disk throughput |
| **M** | Memory-optimized, very high memory (up to 3.8 TB) |
| **DC** | Confidential computing with Intel SGX |

## Common Series Suffixes

- **v5/v4/v3**: Generation (newer is generally better)
- **s**: Premium SSD support
- **d**: Local SSD temp storage
- **a**: AMD processors
- **ls**: Low storage, cost-optimized

## Troubleshooting

1. **"az command not found"**: Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli)
2. **"jq command not found"**: Install jq or use `--no-jq` flag
3. **Authentication issues**: Run `az login` first
4. **No results**: Verify the region name and that your subscription has access to VMs in that region
