# Runbook: GPU and device passthrough (basic)

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

Precondition: IOMMU on (`dmesg | grep -i iommu`), device in its own IOMMU
group. VM must be `machine: q35`; add `hostpci0: <bus:dev.fn>,pcie=1`.
Host must not claim the device (blacklist the driver or bind vfio-pci early).
Config change = write → golden rule + snapshot/backup first.
