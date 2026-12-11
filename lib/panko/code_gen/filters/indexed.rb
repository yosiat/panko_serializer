# frozen_string_literal: true

module Panko::CodeGen
  module Filter
    module Indexed
      # 62 bits per word so every mask and bit test stays an immediate Integer on 64-bit Ruby.
      BITS_PER_WORD = 62
      FULL_WORD = (1 << BITS_PER_WORD) - 1
      FULL_MASKS = (0..BITS_PER_WORD).map { |n| (1 << n) - 1 }.freeze

      module_function

      def build(hash, field_index)
        only = hash[:only]
        except = hash[:except]
        extra = hash.size
        extra -= 1 if hash.key?(:only)
        extra -= 1 if hash.key?(:except)
        stored_hash = (extra > 0) ? hash : nil

        if only
          build_only(only, field_index, stored_hash)
        elsif except
          build_except(except, field_index, stored_hash)
        else
          n = field_index.size
          drops_mask = (n <= BITS_PER_WORD) ? 0 : ::Array.new((n + BITS_PER_WORD - 1) / BITS_PER_WORD, 0)
          Mask.new(stored_hash, drops_mask)
        end
      end

      def build_only(only, field_index, stored_hash = nil)
        n = field_index.size
        if n <= BITS_PER_WORD
          keep = 0
          only.each do |name|
            idx = field_index[name]
            keep |= 1 << idx if idx
          end
          return Mask.new(stored_hash, FULL_MASKS[n] ^ keep)
        end

        word_count = (n + BITS_PER_WORD - 1) / BITS_PER_WORD
        masks = ::Array.new(word_count, 0)
        only.each do |name|
          idx = field_index[name]
          next unless idx
          masks[idx / BITS_PER_WORD] |= 1 << (idx % BITS_PER_WORD)
        end
        last = word_count - 1
        w = 0
        while w < last
          masks[w] = FULL_WORD ^ masks[w]
          w += 1
        end
        masks[last] = FULL_MASKS[n - last * BITS_PER_WORD] ^ masks[last]
        Mask.new(stored_hash, masks)
      end

      def build_except(except, field_index, stored_hash = nil)
        n = field_index.size
        if n <= BITS_PER_WORD
          drops = 0
          except.each do |name|
            idx = field_index[name]
            drops |= 1 << idx if idx
          end
          return Mask.new(stored_hash, drops)
        end

        word_count = (n + BITS_PER_WORD - 1) / BITS_PER_WORD
        masks = ::Array.new(word_count, 0)
        except.each do |name|
          idx = field_index[name]
          next unless idx
          masks[idx / BITS_PER_WORD] |= 1 << (idx % BITS_PER_WORD)
        end
        Mask.new(stored_hash, masks)
      end

      # At most 3 ivars fit the 40-byte RVALUE slot.
      class Mask
        attr_reader :drops_mask

        def initialize(hash, drops_mask)
          @hash = hash
          @drops_mask = drops_mask
          @children_cache = nil
        end

        def drops_masks
          @drops_mask
        end

        def drops?(index)
          return false if index < 0
          if @drops_mask.is_a?(Integer)
            @drops_mask[index] == 1
          else
            word = @drops_mask[index / BITS_PER_WORD]
            return false if word.nil?
            word[index % BITS_PER_WORD] == 1
          end
        end

        # Flat triples [source, field_index, resolved, ...] avoid per-child Hash/Array
        # allocations while still keying by +field_index+ identity (+equal?+) when
        # two Associations share a Source for different classes.
        def child(source, field_index)
          return None if @hash.nil?

          cache = (@children_cache ||= [])
          i = 0
          len = cache.length
          while i < len
            return cache[i + 2] if cache[i] == source && cache[i + 1].equal?(field_index)
            i += 3
          end

          resolved = Indexed.resolve_child(@hash, source, field_index)
          cache.push(source, field_index, resolved)
          resolved
        end
      end

      # +Filter.wrap+ already validated every nested level, so no re-check here.
      def resolve_child(hash, source, field_index)
        sub = hash[source]
        return None unless sub.is_a?(Hash) && !sub.empty?
        build(sub, field_index)
      end
    end
  end
end
