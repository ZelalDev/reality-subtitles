import unittest
from compare_private_acoustic import forward_blocks, BLOCK
from compare_onset_stress import pcm_hash

class PrivateComparisonTests(unittest.TestCase):
    def test_gate_preserves_every_nonzero_and_preroll(self):
        pcm=[0.]*(2*BLOCK+7)+[.000001,-.000001]+[0.]*(2*BLOCK)
        chunks=forward_blocks(pcm,True)
        self.assertEqual(chunks[0][0],2)
        self.assertEqual([x for _,row in chunks for x in row],pcm[BLOCK+7:])
        self.assertEqual([x for _,row in chunks for x in row if x], [.000001,-.000001])
    def test_all_zero_explicit_no_input(self):
        self.assertEqual(forward_blocks([0.]*(2*BLOCK+1),True),[])
    def test_baseline_keeps_short_last_block(self):
        pcm=[0.]*(2*BLOCK)+[.2]
        chunks=forward_blocks(pcm,False)
        self.assertEqual([len(x) for _,x in chunks],[BLOCK,BLOCK,1])
        self.assertEqual(pcm_hash([x for _,row in chunks for x in row]),pcm_hash(pcm))
