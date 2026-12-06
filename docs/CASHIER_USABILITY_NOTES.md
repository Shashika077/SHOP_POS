# First-time cashier exercise notes

Exercise (no coaching): open with **Rs 1,300**, sell a **Rs 350** bill, take **Rs 500**, give **Rs 150** change. Expected drawer **Rs 1,650**. Reprint the bill and reconnect after an offline sale — neither should change that total.

## Automated check

`flutter test test/acceptance_flow_test.dart` includes  
`shop exercise: open 1300, sell 350 for 500, change 150, expected 1650` — **PASS**.

## Where a new cashier may need help (preferred language)

Try the exercise once in **සිංහල** and once in **English** without coaching. Typical help spots:

| Step | Likely friction | What helps |
|---|---|---|
| Sign-in | Opening cash question appears only on a **new** shift | If they cancelled opening, they are signed out — enter PIN again |
| Finding Sell | Usually clear on bottom nav / sidebar | Language toggle is in the header |
| Building the Rs 350 bill | No single Rs 350 demo SKU | Double scoop (Rs 250) + 5 milk toffees (Rs 100), or any mix totaling 350 |
| Take cash | Primary button is **මුදල් ගන්න / Take cash** (not “Pay”) | **Exact amount** fills the bill total |
| Change | Large mint banner: **Give Rs 150 change** | Same wording before save and on the completion screen |
| Next sale / Last receipt | Both on the completion screen | Last receipt / Reprint does **not** create another sale |
| Offline | Banner: **Sale saved on this device** | Sync later keeps the original business date; drawer total unchanged |
| Closing | Reports → Close shift asks for counted cash **first** | Expected amount and difference appear on the second step |

## Pass criteria for a live walkthrough

- Drawer expected stays **Rs 1,650** after reprint and after sync.
- Cashier can switch language and still find **Sell**, **Last receipt**, and **Language** without owner setup.
- Printer / API URL stay under owner setup only.
