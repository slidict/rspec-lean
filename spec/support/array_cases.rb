# frozen_string_literal: true

# Each case is a call of the Lean semantics for an Array operation and the value
# Ruby computes for the same inputs. The inputs cover the empty array, indexes
# out of range and below the start, and duplicates.
module ArrayCases
  ARRAYS = [[], [0], [2, 2], [-3, 0, 3, 3]].freeze
  INDEXES = [-5, -4, -3, -1, 0, 2, 3, 4].freeze
  VALUES = [-3, 0, 2, 9].freeze

  module_function

  def all
    [*single, *pairs, *fetches, *members]
  end

  def single
    ARRAYS.flat_map do |xs|
      [["arrayLength #{xs}", xs.length], ["arraySum #{xs}", xs.sum], ["arrayEmpty #{xs}", xs.empty?],
       ["arrayReverse #{xs}", xs.reverse], *iterations(xs)]
    end
  end

  def iterations(list)
    [["arrayMap #{list} (fun x => x * 2)", list.map { |x| x * 2 }],
     ["arraySelect #{list} (fun x => gt x 0)", list.select { |x| x > 0 }],
     ["arrayReject #{list} (fun x => gt x 0)", list.reject { |x| x > 0 }],
     ["arrayCount #{list} (fun x => gt x 0)", list.count { |x| x > 0 }],
     ["arrayAny #{list} (fun x => lt x 0)", list.any? { |x| x < 0 }],
     ["arrayAll #{list} (fun x => lt x 0)", list.all? { |x| x < 0 }]]
  end

  def pairs
    ARRAYS.product(ARRAYS).flat_map do |xs, ys|
      [["arrayConcat #{xs} #{ys}", xs + ys], ["arrayEqual #{xs} #{ys}", xs == ys],
       ["arrayUnequal #{xs} #{ys}", xs != ys]]
    end
  end

  def fetches
    ARRAYS.product(INDEXES).map { |xs, index| ["arrayFetch #{xs} (#{index}) 9", xs.fetch(index, 9)] }
  end

  def members
    ARRAYS.product(VALUES).map { |xs, value| ["arrayInclude #{xs} (#{value})", xs.include?(value)] }
  end
end
