import 'dart:math' as math;
import 'dart:typed_data';

import '../chords.dart';

const _tiny = 2.2250738585072014e-308; // numpy.finfo(float64).tiny

/// librosa.sequence.transition_loop: stay with probability [stay], else move anywhere else.
Matrix transitionLoop(int states, double stay) {
  final transition = zeros(states, states);
  for (var i = 0; i < states; i++) {
    transition[i].fillRange(0, states, (1.0 - stay) / (states - 1));
    transition[i][i] = stay;
  }
  return transition;
}

/// librosa.sequence.viterbi_discriminative: the most likely state for each column of [prob]
/// (states x steps, columns summing to one), with uniform initial and marginal distributions.
List<int> viterbiDiscriminative(Matrix prob, Matrix transition) {
  final states = prob.length;
  final steps = states == 0 ? 0 : prob[0].length;
  if (steps == 0) return const [];
  final logTrans = [
    for (final row in transition) Float64List.fromList([for (final v in row) math.log(v + _tiny)]),
  ];
  final logUniform = math.log(1.0 / states + _tiny);
  var value = Float64List(states), next = Float64List(states);
  final pointers = List.generate(steps, (_) => Uint16List(states));
  for (var j = 0; j < states; j++) {
    value[j] = math.log(prob[j][0] + _tiny) - logUniform + logUniform;
  }
  for (var t = 1; t < steps; t++) {
    final pointer = pointers[t];
    for (var j = 0; j < states; j++) {
      var best = double.negativeInfinity;
      var from = 0;
      for (var k = 0; k < states; k++) {
        final cost = value[k] + logTrans[k][j];
        if (cost > best) {
          best = cost;
          from = k;
        }
      }
      pointer[j] = from;
      next[j] = math.log(prob[j][t] + _tiny) - logUniform + best;
    }
    final swap = value;
    value = next;
    next = swap;
  }
  final path = List<int>.filled(steps, 0);
  var last = 0;
  for (var j = 1; j < states; j++) {
    if (value[j] > value[last]) last = j;
  }
  path[steps - 1] = last;
  for (var t = steps - 2; t >= 0; t--) {
    path[t] = pointers[t + 1][path[t + 1]];
  }
  return path;
}
