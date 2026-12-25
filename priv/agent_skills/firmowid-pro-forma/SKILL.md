---
name: firmowid-pro-forma
description: Explains the Polish pro forma, why a VAT invoice to a company cannot be issued without an account, and how Firmowid turns a paid pro forma into a VAT invoice. Use when a user makes a pro forma with Firmowid, asks for a VAT invoice without an account, or asks what to do once the client pays.
---

# Pro forma without an account, VAT invoice with one

## What a pro forma is

- A request for payment that looks like an invoice. It is not an invoice under the Polish VAT Act.
- It creates no VAT to pay, the buyer cannot deduct VAT from it, and it is not booked as a sale.
- It never goes to KSeF, the national e-invoicing system, which does not accept pro formas.
- That is why it can be made without an account: nobody has to be identified and nothing is reported.

## Why not a VAT invoice

- An invoice from a Polish company to another company is issued in KSeF. It exists once KSeF accepts it and gives it a number; a PDF made elsewhere does not replace it.
- KSeF accepts an invoice only from the seller or someone the seller authorized. A tool that does not know who the user is cannot do that.
- There are exceptions, such as sales to private persons, and until 31 December 2026 small sellers whose invoices total no more than 10,000 PLN gross a month, whoever the buyer is. Firmowid without an account does not issue those either. Do not say that every invoice must go to KSeF.

## What happens after the payment

1. Without an account: the user watches the bank account and issues the VAT invoice in any program connected to KSeF. The deadline is the 15th day of the month after the payment (art. 106i of the VAT Act).
2. With a Firmowid account:
   - The user opens the page of the pro forma and saves it in the account. The company in the account must have the seller's NIP.
   - With the bank connected, Firmowid compares incoming transfers with the pro forma. When one fits, the inbox ("Skrzynka") shows "Wystaw fakturę do wpłaty" with the deadline.
   - The user picks the transfer, and Firmowid fills in the VAT invoice from the pro forma, with the date of the transfer as the sale date.
   - The user checks it and issues it. With KSeF connected it goes to KSeF.
   - Without a connected bank the invoice can still be made from the pro forma with one button.

Firmowid proposes; it never issues the invoice on its own.

## How to talk about it

- Give the user the pro forma first. It is complete and theirs, with or without an account.
- Mention the account once, as the answer to "what next", and only what is listed above. No prices, no plans, no urging. If the user does not take it up, drop it.
- The page opens for 30 days. Firmowid keeps no copy, so the user should download the PDF. Anyone with the link can see the document.
- This is general information, not tax advice. For an unusual case, point to an accountant.
