# Host admin dashboard on VPS (no domain)

Public URL example: `http://173.249.50.120/`

## One-time install (as root)

```bash
sudo -i
mkdir -p /home/shop
cd /home/shop
curl -fsSL https://raw.githubusercontent.com/Shashika077/SHOP_POS/main/scripts/deploy_vps.sh | bash
```

Or clone first, then run the script:

```bash
sudo -i
mkdir -p /home/shop
cd /home/shop
git clone https://github.com/Shashika077/SHOP_POS.git
cd SHOP_POS
bash scripts/deploy_vps.sh
```

## After install

- Dashboard: `http://YOUR_VPS_IP/`
- Login user: `owner`
- Password: printed by the script (also `/root/shop_owner_password.txt`)

## Update code later

```bash
cd /home/shop/SHOP_POS
sudo -u shop git pull
sudo systemctl restart cools-spot
```

## Important path tip

`mkdir -p /home/shop` then use:

```bash
cd /home/shop
```

Not `cd shop` from `/root` (that looks for `/root/shop`).
