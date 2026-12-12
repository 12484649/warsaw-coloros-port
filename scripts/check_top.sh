#!/bin/bash
cd /mnt/e/museeee/reference_dada
for p in system_a odm_a vendor_a system_ext_a product_a; do echo "== $p"; ls out/top/$p 2>/dev/null; du -sh out/top/$p 2>/dev/null; done
