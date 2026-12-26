require "../../../spec_helper"

{% if LibLLVM::BUILT_TARGETS.includes?(:webassembly) %}
  LLVM.init_webassembly
{% end %}

private def abi
  triple = "wasm32-unknown-wasi"
  target = LLVM::Target.from_triple(triple)
  machine = target.create_target_machine(triple)
  machine.enable_global_isel = false
  Crystal::ABI::Wasm32.new(machine)
end

private def test(msg, *, file = __FILE__, line = __LINE__, &block : Crystal::ABI, LLVM::Context, Crystal::Program ->)
  it msg, file: file, line: line do
    abi = abi()
    program = Crystal::Program.new
    ctx = program.llvm_typer.llvm_context
    block.call(abi, ctx, program)
  end
end

private def extern_union_of(program, types)
  union_type = program.extern_struct_of(types)
  union_type.extern_union = true
  union_type
end

private def test_direct(abi, program, type, scalar, *, file = __FILE__, line = __LINE__)
  info = abi.abi_info([type] of Crystal::Type, type, program.llvm_typer)
  info.arg_types.size.should eq(1), file: file, line: line

  llvm_type = program.llvm_typer.llvm_type(type)
  info.arg_types[0].should eq(Crystal::ABI::ArgType.direct(llvm_type, cast: scalar)), file: file, line: line
  info.return_type.should eq(Crystal::ABI::ArgType.direct(llvm_type, cast: scalar)), file: file, line: line
  info.sret?.should be_false, file: file, line: line
end

private def test_indirect(abi, ctx, program, type, *, file = __FILE__, line = __LINE__)
  info = abi.abi_info([type] of Crystal::Type, type, program.llvm_typer)
  info.arg_types.size.should eq(1), file: file, line: line

  llvm_type = program.llvm_typer.llvm_type(type)
  info.arg_types[0].should eq(Crystal::ABI::ArgType.indirect(llvm_type, ctx.type_attribute(:by_val, llvm_type))), file: file, line: line
  info.return_type.should eq(Crystal::ABI::ArgType.indirect(llvm_type, ctx.type_attribute(:struct_ret, llvm_type))), file: file, line: line
  info.sret?.should be_true, file: file, line: line
end

class Crystal::ABI
  describe Wasm32 do
    {% if LibLLVM::BUILT_TARGETS.includes?(:webassembly) %}
      describe "align" do
        test "for integer" do |abi, ctx|
          abi.align(ctx.int1).should be_a(::Int32)
          abi.align(ctx.int1).should eq(1)
          abi.align(ctx.int8).should eq(1)
          abi.align(ctx.int16).should eq(2)
          abi.align(ctx.int32).should eq(4)
          abi.align(ctx.int64).should eq(8)
        end

        test "for pointer" do |abi, ctx|
          abi.align(ctx.pointer).should eq(4)
        end

        test "for float" do |abi, ctx|
          abi.align(ctx.float).should eq(4)
        end

        test "for double" do |abi, ctx|
          abi.align(ctx.double).should eq(8)
        end

        test "for struct" do |abi, ctx|
          abi.align(ctx.struct([ctx.int32, ctx.int64])).should eq(8)
          abi.align(ctx.struct([ctx.int8, ctx.int16])).should eq(2)
        end

        test "for packed struct" do |abi, ctx|
          abi.align(ctx.struct([ctx.int32, ctx.int64], packed: true)).should eq(1)
        end

        test "for array" do |abi, ctx|
          abi.align(ctx.int16.array(10)).should eq(2)
        end
      end

      describe "size" do
        test "for integer" do |abi, ctx|
          abi.size(ctx.int1).should be_a(::Int32)
          abi.size(ctx.int1).should eq(1)
          abi.size(ctx.int8).should eq(1)
          abi.size(ctx.int16).should eq(2)
          abi.size(ctx.int32).should eq(4)
          abi.size(ctx.int64).should eq(8)
        end

        test "for pointer" do |abi, ctx|
          abi.size(ctx.pointer).should eq(4)
        end

        test "for float" do |abi, ctx|
          abi.size(ctx.float).should eq(4)
        end

        test "for double" do |abi, ctx|
          abi.size(ctx.double).should eq(8)
        end

        test "for struct" do |abi, ctx|
          abi.size(ctx.struct([ctx.int32, ctx.int64])).should eq(16)
          abi.size(ctx.struct([ctx.int16, ctx.int8])).should eq(4)
          abi.size(ctx.struct([ctx.int32, ctx.int8, ctx.int8])).should eq(8)
        end

        test "for packed struct" do |abi, ctx|
          abi.size(ctx.struct([ctx.int32, ctx.int64], packed: true)).should eq(12)
        end

        test "for array" do |abi, ctx|
          abi.size(ctx.int16.array(10)).should eq(20)
        end
      end

      describe "abi_info" do
        test "does with primitives" do |abi, ctx, program|
          arg_types = [program.int32, program.int64, program.float32, program.float64, program.pointer_of(program.int8)]
          return_type = program.int8

          info = abi.abi_info(arg_types, return_type, program.llvm_typer)
          info.arg_types.size.should eq(5)

          info.arg_types[0].should eq(ArgType.direct(ctx.int32))
          info.arg_types[1].should eq(ArgType.direct(ctx.int64))
          info.arg_types[2].should eq(ArgType.direct(ctx.float))
          info.arg_types[3].should eq(ArgType.direct(ctx.double))
          info.arg_types[4].should eq(ArgType.direct(ctx.pointer))
          info.return_type.should eq(ArgType.direct(ctx.int8))
          info.sret?.should be_false
        end

        test "does with void return" do |abi, ctx, program|
          info = abi.abi_info([] of Crystal::Type, program.nil, program.llvm_typer)
          info.arg_types.should be_empty
          info.return_type.should eq(ArgType.direct(ctx.void))
          info.sret?.should be_false
        end

        test "does with structs of a single scalar" do |abi, ctx, program|
          test_direct(abi, program, program.extern_struct_of([program.int8]), ctx.int8)
          test_direct(abi, program, program.extern_struct_of([program.int64]), ctx.int64)
          test_direct(abi, program, program.extern_struct_of([program.float32]), ctx.float)
          test_direct(abi, program, program.extern_struct_of([program.float64]), ctx.double)
          test_direct(abi, program, program.extern_struct_of([program.pointer_of(program.int8)]), ctx.pointer)
        end

        test "does with nested structs of a single scalar" do |abi, ctx, program|
          inner = program.extern_struct_of([program.float32])
          test_direct(abi, program, program.extern_struct_of([inner]), ctx.float)
        end

        test "does with structs of a single-element array" do |abi, ctx, program|
          array = program.static_array_of(program.float64, 1)
          test_direct(abi, program, program.extern_struct_of([array]), ctx.double)
        end

        test "does with structs of a single scalar and empty arrays" do |abi, ctx, program|
          empty = program.static_array_of(program.float32, 0)
          test_direct(abi, program, program.extern_struct_of([empty, program.int32]), ctx.int32)
          test_direct(abi, program, program.extern_struct_of([program.int32, empty]), ctx.int32)
        end

        test "does with unions of a single scalar" do |abi, ctx, program|
          test_direct(abi, program, extern_union_of(program, [program.float32]), ctx.float)
        end

        test "does with structs of two scalars" do |abi, ctx, program|
          test_indirect(abi, ctx, program, program.extern_struct_of([program.float32, program.float32]))
          test_indirect(abi, ctx, program, program.extern_struct_of([program.int8, program.int8]))
        end

        test "does with structs of a multiple-element array" do |abi, ctx, program|
          array = program.static_array_of(program.float32, 2)
          test_indirect(abi, ctx, program, program.extern_struct_of([array]))
        end

        test "does with nested structs of multiple scalars" do |abi, ctx, program|
          inner = program.extern_struct_of([program.int32, program.int32])
          test_indirect(abi, ctx, program, program.extern_struct_of([inner]))

          inner = program.extern_struct_of([program.int32])
          test_indirect(abi, ctx, program, program.extern_struct_of([inner, inner]))
        end

        test "does with unions of multiple scalars" do |abi, ctx, program|
          union_type = extern_union_of(program, [program.float32, program.int32])
          test_indirect(abi, ctx, program, union_type)
          test_indirect(abi, ctx, program, program.extern_struct_of([union_type]))
        end

        test "does with large structs" do |abi, ctx, program|
          array = program.static_array_of(program.int64, 8)
          test_indirect(abi, ctx, program, program.extern_struct_of([array, program.int8]))
        end
      end
    {% end %}
  end
end
