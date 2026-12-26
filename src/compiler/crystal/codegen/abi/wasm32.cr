require "../abi"

class Crystal::ABI::Wasm32 < Crystal::ABI
  def abi_info(args_types : Array(Type), return_type : Type, llvm_typer : LLVMTyper) : FunctionType
    rty = llvm_typer.llvm_c_return_type(return_type)
    ret_ty = classify(return_type, rty, :struct_ret, llvm_typer)

    arg_tys = args_types.map do |arg_type|
      classify(arg_type, llvm_typer.llvm_c_type(arg_type), :by_val, llvm_typer)
    end

    FunctionType.new(arg_tys, ret_ty)
  end

  def align(type : LLVM::Type)
    target_data.abi_alignment(type).to_i32
  end

  def size(type : LLVM::Type)
    target_data.abi_size(type).to_i32
  end

  private def aggregate?(type)
    case type.kind
    when .struct?, .array?
      true
    else
      false
    end
  end

  # Follows the C ABI that clang implements for WebAssembly:
  # https://github.com/WebAssembly/tool-conventions/blob/main/BasicCABI.md
  #
  # Scalars are passed and returned directly. A struct or union that consists
  # of a single scalar, after flattening nested aggregates and arrays of
  # length 1, is passed and returned as that scalar. Any other aggregate is
  # passed indirectly: arguments as a pointer to a copy made by the caller
  # (`byval`), return values through a pointer that the caller passes as the
  # first argument (`sret`).
  private def classify(type : Type, llvm_type : LLVM::Type, indirect_attr : LLVM::AttributeKind, llvm_typer : LLVMTyper) : ArgType
    return ArgType.direct(llvm_type) unless aggregate?(llvm_type)

    if scalar = single_scalar(type, llvm_typer)
      if size(scalar) == size(llvm_type)
        return ArgType.direct(llvm_type, scalar)
      end
    end

    ArgType.indirect(llvm_type, llvm_typer.llvm_context.type_attribute(indirect_attr, llvm_type))
  end

  # Returns the scalar type that *type* consists of if it's a lib struct or
  # union with exactly one scalar, `nil` otherwise.
  private def single_scalar(type : Type, llvm_typer : LLVMTyper) : LLVM::Type?
    type = type.remove_typedef
    return unless type.extern?

    count, scalar = count_scalars(type, llvm_typer)
    scalar if count == 1
  end

  # Returns the number of scalars inside *type*, capped at 2, and the type of
  # the scalar if there is exactly one.
  private def count_scalars(type : Type, llvm_typer : LLVMTyper) : {Int32, LLVM::Type?}
    type = type.remove_typedef

    case type
    when StaticArrayInstanceType
      size = type.size.as(NumberLiteral).value.to_i
      count, scalar = count_scalars(type.element_type, llvm_typer)
      count = {count.to_i64 * size, 2_i64}.min.to_i
      {count, count > 0 ? scalar : nil}
    when .extern?
      count = 0
      scalar = nil
      type.all_instance_vars.each_value do |ivar|
        ivar_type = ivar.type
        next if ivar_type.void?

        ivar_count, ivar_scalar = count_scalars(ivar_type, llvm_typer)
        count += ivar_count
        scalar = ivar_scalar if ivar_count > 0
        break if count > 1
      end
      { {count, 2}.min, scalar }
    else
      llvm_type = llvm_typer.llvm_embedded_c_type(type)
      if aggregate?(llvm_type)
        {2, nil}
      else
        {1, llvm_type}
      end
    end
  end
end
