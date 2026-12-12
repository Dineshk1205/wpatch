# Patch web server

One folder on any web server, reachable from the Windows VMs and from AAP:

```text
http://<server>/<folder>/
├── windows11.0-kb5043080-x64_....msu
├── windows11.0-kb5143580-x64_....msu
└── SHA256SUMS.txt        <- the list AAP reads:  <sha256>  <file name>
```

After every change in the folder, rebuild the list:

```bash
./make-sha256sums.sh /var/www/html/patch
```

Rules:

- File names must contain the KB number (Microsoft catalog names do). AAP installs by KB number,
  oldest first, so a checkpoint update goes before the latest update.
- Each file is checked against its sha256 before it is installed.
- Put the folder URL on the AAP job template as `win_patch_base_url`.
