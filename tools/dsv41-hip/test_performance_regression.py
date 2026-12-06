import unittest
from performance_regression import direction,interval

class RegressionTests(unittest.TestCase):
 def test_one_run_cannot_claim_improvement(self):
  self.assertEqual(direction(interval([.01])),'insufficient independent runs')
 def test_repeated_positive_run_effects_can_qualify_a_small_gain(self):
  result=interval([.007,.0075,.008,.0072])
  self.assertEqual(result['clusters'],4)
  self.assertEqual(direction(result),'improvement')
 def test_negative_effects_are_regressions(self):
  self.assertEqual(direction(interval([-.01,-.011,-.0105,-.0102])),'regression')
 def test_variable_signs_remain_inconclusive(self):
  self.assertEqual(direction(interval([-.01,.01])),'inconclusive')

if __name__=='__main__':unittest.main()
