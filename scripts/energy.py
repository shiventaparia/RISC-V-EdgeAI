"""Reduce paired board-power measurements. No prefilled energy results."""
import argparse
import csv
import math
from statistics import mean, stdev


def reduce_runs(rows, watt_error, second_error):
    if not all(math.isfinite(x) and x>=0 for x in (watt_error, second_error)):
        raise ValueError("Supply nonnegative absolute meter and gate error bounds")
    energies, bounds = [], []
    for r in rows:
        if r["led"] != "1110":
            raise ValueError("Incomplete or faulted batch")
        a, p, b, t = (float(r[k]) for k in ("before_W","active_W","after_W","gate_s"))
        if not all(math.isfinite(x) and x>0 for x in (a,p,b,t)) or abs(t-12.89)>0.2:
            raise ValueError("Check units, missing data or gate duration")
        delta = p-(a+b)/2
        # Joules * 1e6 microjoules/J / 1e6 completed inferences.
        energies.append(delta*t)
        dp = 2*watt_error + abs(a-b)/2
        bounds.append(dp*t + (abs(delta)+dp)*second_error)
    if len(energies)<3:
        raise ValueError("Need at least three independent paired runs")
    return mean(energies), stdev(energies)/math.sqrt(len(energies)), mean(bounds)


if __name__=="__main__":
    p = argparse.ArgumentParser()
    p.add_argument("csv")
    p.add_argument("--watt-error",type=float,required=True)
    p.add_argument("--second-error",type=float,required=True)
    args=p.parse_args()
    with open(args.csv,encoding="utf-8-sig",newline="") as f:
        value,se,bound=reduce_runs(csv.DictReader(f),args.watt_error,args.second_error)
    print(f"Incremental board energy {value:.6g} uJ/inference, standard error {se:.4g}, "
          f"meter + drift allowance {bound:.4g}")
    if value<=bound+2*se:
        print("Unresolved against the stated noise and error allowance.")
