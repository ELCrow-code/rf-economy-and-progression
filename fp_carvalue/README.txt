fp_carvalue  (FiveM Project 2026-12-04)
=========================================
1. Car value. Every owned car has a ledger (table fp_vehicle_ledger, keyed by plate):
   - purchase_paid: PDM cash price, finance down payment, then every dealership finance payment as it is
     actually paid (qbx_vehicleshop + fp_finance /loans), Police Fleet desk price, police auction price.
   - upgrades_spent: LS Customs performance + cosmetic charges, including fp_finance upgrade-loan payments.
   - repairs_spent: recorded for history only, never adds value.
   Value = (90% of purchase_paid + 100% of upgrades_spent) x condition, condition = average of engine and
   body health / 1000 (never below 25%). Cars with nothing on record (prizes, boosts) use 50% of catalog.
   Used by Larry's (dealer buyback pays it, listings prefill it as the suggested price) and /transfervehicle
   (both players are told the suggested price). The ledger follows the car on player sales, so trading a car
   between friends at an inflated price does not raise what Larry pays.
   Financed, impounded, police-seized and personal police cars cannot be sold at Larry's or transferred.
   On first start, cars already owned are backfilled once: catalog price minus finance still owed, plus an
   estimate of the saved performance/cosmetic mods (marked estimated = 1).

2. Police Fleet desk. Mission Row car garage spots get a third target option, "Police Fleet desk".
   On-duty LSPD/BCSO/SASP officers buy their rank's lineup at catalog price (cash, then bank). The car is a
   normal owned vehicle in the 'police' garage (Mission Row back lot). It can only be taken out by an on-duty
   officer and only parked in the police garage. Leaving the force LOCKS the car (not bought back); it works
   again if they are re-hired. Officers can sell a car back at the desk (same value formula) while on duty.
   The free shared fleet is now basic cruiser + bike + transport van. The helicopter is unchanged.

3. Forfeiture (separate from impound):
   /forfeit [plate] [reportId] [reason]   on-duty Sergeant+. MDT report must charge the owner with
                                          "Vehicle Forfeiture - Vehicle Used in a Felony" (P.C. 99001) and be
                                          linked to an MDT case, or the owner must have an active warrant.
   /forfeitconfirm [id]                   second on-duty officer, or an on-duty Lieutenant+.
   /forfeitappeal [id] [text]             owner, within 3 days.
   /forfeitrule [id] uphold|overturn [note]  on-duty Lieutenant+.
   /forfeitures                           list.
   After the appeal window the car is listed at Larry's as "LSPD Auction" (seller LSPD_SEIZED). The price
   goes to the police society account (Renewed-Banking). The requesting and confirming officers cannot buy it.
   Finance still owed is recorded on the case (fp_forfeitures.finance_balance) and written off at auction.
   Every step is logged to mdt_audit_logs (entity_type vehicle_forfeiture).

Settings: config.lua. Tables are created on start; fp_carvalue.sql is only a reference.
