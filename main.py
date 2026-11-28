#!/usr/bin/env python3
"""Command line interface for the Retail Sales & Inventory Management System."""
import argparse
import sys

import mysql.connector
from tabulate import tabulate

from app import benchmark, db, reports, services


def show(rows, title=None):
    if title:
        print(f"\n=== {title} ===")
    print(tabulate(rows, headers="keys", tablefmt="psql") if rows else "(no rows)")


def parse_item(text: str):
    try:
        pid, qty = text.split(":")
        return int(pid), int(qty)
    except ValueError:
        raise argparse.ArgumentTypeError("use PRODUCT_ID:QTY, e.g. 3:2")


def build_parser():
    p = argparse.ArgumentParser(description="Retail Sales & Inventory Management System")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("init", help="create database, schema, triggers, indexes (+ sample data)")
    s.add_argument("--no-seed", action="store_true", help="skip sample data")

    s = sub.add_parser("report", help="run an analytical report (or 'all' / 'list')")
    s.add_argument("name", nargs="?", default="list")

    sub.add_parser("low-stock", help="products at or below their reorder level")

    s = sub.add_parser("order", help="place an order in a single transaction")
    s.add_argument("--customer", type=int, required=True)
    s.add_argument("--item", type=parse_item, action="append", required=True,
                   metavar="PRODUCT_ID:QTY", help="repeat for multiple lines")

    s = sub.add_parser("cancel", help="cancel an order (stock is returned)")
    s.add_argument("order_id", type=int)

    s = sub.add_parser("restock", help="receive stock from a supplier")
    s.add_argument("--product", type=int, required=True)
    s.add_argument("--qty", type=int, required=True)

    s = sub.add_parser("benchmark", help="measure the effect of the indexes")
    s.add_argument("--orders", type=int, default=50_000)
    return p


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        if args.cmd == "init":
            print("Initialising database ...")
            db.init_database(seed=not args.no_seed)
            print("Done.")
        elif args.cmd == "report":
            available = reports.load_reports()
            if args.name == "list":
                show([{"name": k, "description": v["title"]} for k, v in available.items()],
                     "Available reports")
            else:
                for key in (available if args.name == "all" else [args.name]):
                    title, rows = reports.run_report(key)
                    show(rows, title)
        elif args.cmd == "low-stock":
            show(services.get_low_stock(), "Low stock products")
        elif args.cmd == "order":
            res = services.place_order(args.customer, args.item)
            print(f"Order #{res['order_id']} placed: {res['lines']} line(s), total {res['total_amount']}")
        elif args.cmd == "cancel":
            services.cancel_order(args.order_id)
            print(f"Order #{args.order_id} cancelled and stock returned.")
        elif args.cmd == "restock":
            qty = services.restock_product(args.product, args.qty)
            print(f"Product {args.product} now has {qty} units on hand.")
        elif args.cmd == "benchmark":
            benchmark.run(args.orders)
    except (services.InventoryError, ValueError, KeyError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    except mysql.connector.Error as exc:
        print(f"Database error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
