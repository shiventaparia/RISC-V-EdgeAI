"""Synthetic arithmetic unit tests only."""
import unittest
from energy import reduce_runs


class Energy(unittest.TestCase):
    def test_paired(self):
        r=dict(before_W=2,active_W=3,after_W=2,gate_s=12.89,led="1110")
        v,s,b=reduce_runs([r]*3,0.01,0)
        self.assertAlmostEqual(v,12.89)
        self.assertAlmostEqual(s,0)
        self.assertAlmostEqual(b,0.2578)
        self.assertLess(reduce_runs([dict(r,active_W=1)]*3,0,0)[0],0)
        for bad in (dict(r,led="1111"),dict(r,gate_s=1),dict(r,before_W="nan")):
            with self.assertRaises(ValueError):
                reduce_runs([r,r,bad],0,0)


if __name__=="__main__":
    unittest.main()
