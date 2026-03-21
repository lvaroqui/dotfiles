#!/usr/bin/env python3

import csv
import sys
import os
from datetime import datetime
import re


def process_bourso_csv(input_file, months):
    with open(input_file, mode="r", encoding="utf-8") as file:
        reader = csv.DictReader(file, delimiter=";")
        accounts = {}
        for row in reader:
            account_label = row["accountLabel"]

            if account_label == "VISA ULTIM":
                label = row["label"]
                match = re.search(r"(\d{2}/\d{2}/\d{2})", label)
                if match:
                    description = label
                    date = match.group(1)
                else:
                    raise ValueError(f"Unexpected label format: {label}")
                try:
                    dt = datetime.strptime(date, "%d/%m/%y")
                    date = dt.strftime("%Y-%m-%d")
                except ValueError:
                    pass
            else:
                date = row["dateVal"]
                description = row["label"]

            account = "À trier"
            amount = row["amount"]

            transactionMonth = date.split("-")[1]
            print(
                f"Processing transaction: {date} - {description} - {amount} (Month: {transactionMonth})"
            )
            if transactionMonth not in months:
                continue

            accounts[account_label] = accounts.get(account_label, [])
            accounts[account_label].append(
                {
                    "date": date,
                    "description": description,
                    "account": account,
                    "amount": amount,
                }
            )

    for account_label, rows in accounts.items():
        print(f"Account: {account_label}")
        filename = f"bourso-{account_label.replace(' ', '_').lower()}.csv"
        with open(filename, "w", newline="", encoding="utf-8") as f:
            writer = csv.DictWriter(
                f,
                fieldnames=["date", "description", "account", "amount"],
                delimiter=";",
            )
            writer.writeheader()
            writer.writerows(rows)
        print(f"Wrote {len(rows)} rows to {filename}")


if __name__ == "__main__":
    input_file = sys.argv[1]
    months = sys.argv[2].split(",")
    process_bourso_csv(input_file, months)
