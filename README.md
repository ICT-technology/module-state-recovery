# Module State Recovery Script (Educational Use Only)

⚠️ **Disclaimer**: This script exists for **educational purposes only**.  
It must **not** be used in production environments. Not because we hate to share, but because of the dangers.
ICT.technology KLG expressly rejects any liability for damages, data loss, or outages resulting from the use or misuse of this script.  

The script demonstrates techniques for handling Terraform state inconsistencies, including backup, module detection, optional "mv-first" state migration via a mapping file, and safe preview mode. It is intended to help engineers understand advanced state surgery scenarios, but it is not hardened for enterprise-grade use.  

Commercial usage is prohibited under the license (see below).

---

## How It Works

- **State Backup**  
  Before any operation, the script creates a JSON backup of your current Terraform state.  

- **Plan & JSON Export**  
  A Terraform plan is executed and exported to JSON, which is then parsed to detect modules that show changes.  

- **Candidate Modules & Resources**  
  Based on the plan, affected modules and their state addresses are identified.  

- **mv-first Strategy with `moves.txt`**  
  Before removing resources from the state, the script allows you to define a `moves.txt` file to rename or move resources safely with `terraform state mv`.  
  - Each line has the format:  
    ```
    SRC DEST
    ```
    Example:  
    ```
    module.network.oci_core_subnet.this["subnet-app"] module.vpc.oci_core_subnet.this["subnet-app"]
    ```
  - This ensures that existing cloud resources are kept and simply mapped to a new address, instead of being destroyed and recreated.  

- **Preview & Dry-Run**  
  By default, the script runs in **Dry-Run mode**. It previews which addresses would be moved or removed, but does not change anything.  

- **Confirmation**  
  To apply changes, you must run the script with `CONFIRM=1`.  
  Example:  
  ```bash
  CONFIRM=1 ./module-state-recovery.sh
````

* **Safe Cleanup**
  Resources not covered by `moves.txt` are removed from the state only if necessary, and a post-operation backup is created.

---

## Worked Example: Using `moves.txt`

Imagine you renamed a module in your Terraform code from `module.network` to `module.vpc`.
Terraform will see these as completely new resources, but they already exist in the cloud.
To avoid deletion and recreation, you can use `moves.txt`.

### Step 1: Identify Old and New Addresses

Run:

```bash
terraform state list
```

Suppose you see:

```
module.network.oci_core_subnet.this["subnet-app"]
```

After renaming in your code, Terraform expects:

```
module.vpc.oci_core_subnet.this["subnet-app"]
```

### Step 2: Create `moves.txt`

Add a line to `moves.txt`:

```
module.network.oci_core_subnet.this["subnet-app"] module.vpc.oci_core_subnet.this["subnet-app"]
```

You can add multiple lines if multiple resources moved.

### Step 3: Dry-Run

Run the script without confirmation:

```bash
./module-state-recovery.sh
```

It will preview:

```
[preview] Planned moves:
  terraform state mv module.network.oci_core_subnet.this["subnet-app"] module.vpc.oci_core_subnet.this["subnet-app"]
```

### Step 4: Apply with Confirmation

If the preview looks correct, run:

```bash
CONFIRM=1 ./module-state-recovery.sh
```

This executes the safe `terraform state mv` for you.
No resources are destroyed, no downtime is introduced.

---

## Script Disclaimer Header

Add this at the very top of the script file:

```bash
# =============================================================================
# ICT.technology KLG - Module State Recovery Script (Educational Only)
#
# DISCLAIMER:
# This script is provided strictly for educational purposes.
# Do NOT use this script in production environments.
# ICT.technology KLG disclaims all warranties and liability for
# any damage, outage, or data loss caused by the use of this script.
#
# License: Business Source License (BSL) - Non-Commercial Use Only
# For commercial use, a separate license agreement is required.
# Contact: ralf.ramge@ict.technology
# =============================================================================
```

---

## Support

For issues, questions, or contributions, please contact:

Author: Ralf Ramge ([ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology))
Company: *ICT.technology KLG* ([https://ict.technology](https://ict.technology))

---

## License

**Business Source License (BSL) - Non-Commercial Use Only**

This software is licensed under the Business Source License. You may use this software for non-commercial purposes only. Commercial use requires a separate license agreement.

For commercial licensing inquiries, please contact: [ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology)

Business Source License 1.1

Copyright (c) 2025 *ICT.technology KLG*

Licensed under the Business Source License 1.1 (the "License");
you may not use this file except in compliance with the License.

Non-commercial use of this software is permitted.

For commercial use, please contact [ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology)
The full license text is available at: [https://mariadb.com/bsl11/](https://mariadb.com/bsl11/)

```
