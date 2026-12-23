# credo:disable-for-this-file Credo.Check.Readability.LargeNumbers

defmodule GenMCP.Suite.ToolTest do
  use ExUnit.Case, async: true

  # Spec 004: tools speak the V2607 vocabulary and share the server return
  # contract — `call/3` returns `{:result, result}` | `{:stream, tool_state}` |
  # `{:error, reason}` (no channel in returns), and the dispatcher's
  # validation failure is `{:error, {:invalid_params, reason}}`.

  import GenMCP.Test.Helpers

  alias GenMCP.MCP.V2607, as: MCP
  alias GenMCP.Suite.Tool

  defmacro env_mod do
    %{function: {fun, _}, line: line} = __CALLER__

    fun
    |> Atom.to_string()
    |> String.replace(" ", "_")
    |> Kernel.<>(Integer.to_string(line))
    |> Macro.camelize()
    |> List.wrap()
    |> Module.concat()
  end

  # Defined at module scope (not inside a test) on purpose: a module defined
  # inside a test body compiles at runtime, where the compiler does not surface
  # a redundant-clause warning. At module scope it compiles with the file, so if
  # `use GenMCP.Suite.Tool` ever generates a competing validate_request/2
  # alongside this hand-written one, the warning shows up here.
  defmodule ManualValidateRequestTool do
    use GenMCP.Suite.Tool,
      name: "some_name",
      input_schema: %{
        type: :object,
        properties: %{
          foo: %{type: :integer}
        },
        required: [:foo]
      }

    alias GenMCP.MCP.V2607, as: MCP

    # Hand-written alongside :input_schema. This clause must be the one used,
    # not the schema-based validator that `use` would otherwise generate. It
    # accepts anything and signals that it ran, so the test can prove it was
    # called rather than infer it from the result.
    @impl true
    def validate_request(req, _) do
      send(self(), :validate_request_called)
      {:ok, req}
    end

    @impl true
    def call(req, _channel, _) do
      {:result, MCP.call_tool_result(_data: req.params.arguments)}
    end
  end

  describe "with using macro" do
    test "defines nothing" do
      defmodule UseNothing do
        use GenMCP.Suite.Tool, behaviour: false
      end

      assert nil == UseNothing.info(:name, nil)
      assert nil == UseNothing.info(:description, nil)
      assert nil == UseNothing.info(:annotations, nil)
      assert nil == UseNothing.info(:title, nil)

      # Name should be defined
      assert_raise ArgumentError, ~r{must define a valid name}, fn ->
        Tool.describe(UseNothing)
      end
    end

    test "can pass info to 'use'" do
      defmodule UseName do
        use GenMCP.Suite.Tool, behaviour: false, name: "foo"
      end

      # name is defined
      assert "foo" == UseName.info(:name, nil)

      # description is nil
      assert nil == UseName.info(:description, nil)
      assert nil == UseName.info(:annotations, nil)
      assert nil == UseName.info(:title, nil)

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(UseName)
      end
    end

    test "can override use" do
      # Compilation should put the generated heads after the user heads

      defmodule UseNameCustomDescr do
        use GenMCP.Suite.Tool, behaviour: false, name: "foo"

        def info(:name, _) do
          "bar"
        end

        def info(:description, _) do
          "descr"
        end
      end

      # name is overriden
      assert "bar" == UseNameCustomDescr.info(:name, nil)

      # description is defined
      assert "descr" == UseNameCustomDescr.info(:description, nil)

      # still not defined
      assert nil == UseNameCustomDescr.info(:annotations, nil)
      assert nil == UseNameCustomDescr.info(:title, nil)

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(UseNameCustomDescr)
      end
    end

    test "combines use options with info clauses" do
      defmodule UseMixedInfos do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "foo",
          title: "Foo",
          input_schema: %{},
          annotations: %{readOnlyHint: true}

        def info(:description, arg) do
          "descr #{arg}"
        end

        def info(:annotations, _) do
          %{destructiveHint: true}
        end
      end

      # options without a matching clause are kept
      assert "foo" == UseMixedInfos.info(:name, :some_arg)
      assert "Foo" == UseMixedInfos.info(:title, :some_arg)

      # clauses receive the arg
      assert "descr some_arg" == UseMixedInfos.info(:description, :some_arg)

      # a clause takes precedence over the option for the same key
      assert %{destructiveHint: true} == UseMixedInfos.info(:annotations, :some_arg)

      # neither option nor clause
      assert nil == UseMixedInfos.info(:_meta, :some_arg)

      assert %MCP.Tool{
               _meta: nil,
               annotations: %{destructiveHint: true},
               description: "descr some_arg",
               inputSchema: %{},
               name: "foo",
               outputSchema: nil,
               title: "Foo"
             } == Tool.describe({UseMixedInfos, :some_arg})
    end

    test "supports annotations map in macro" do
      # Checks that maps get macro-escaped

      defmodule UseAnnots do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "foo",
          annotations: %{
            destructiveHint: true,
            idempotentHint: true,
            openWorldHint: true,
            readOnlyHint: true,
            title: "hello"
          }
      end

      assert %{
               destructiveHint: true,
               idempotentHint: true,
               openWorldHint: true,
               readOnlyHint: true,
               title: "hello"
             } == UseAnnots.info(:annotations, nil)

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(UseAnnots)
      end
    end

    test "supports _meta map in macro" do
      defmodule UseMeta do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "foo",
          input_schema: %{},
          _meta: %{"securitySchemes" => [%{"type" => "noauth"}]}
      end

      assert %{"securitySchemes" => [%{"type" => "noauth"}]} == UseMeta.info(:_meta, nil)

      assert %MCP.Tool{
               _meta: %{"securitySchemes" => [%{"type" => "noauth"}]},
               annotations: nil,
               description: nil,
               inputSchema: %{},
               name: "foo",
               outputSchema: nil,
               title: nil
             } == Tool.describe(UseMeta)
    end

    test "raises on invalid infos" do
      # _meta
      assert_raise ArgumentError, ~r{:_meta .* must be a map}, fn ->
        defmodule InvalidMeta do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            _meta: "not a map"
        end
      end

      # name
      assert_raise ArgumentError, ~r{name .* must be a non blank string}, fn ->
        defmodule InvalidName do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: ""
        end
      end

      # annotations
      assert_raise ArgumentError, ~r{annotations .* must be a map}, fn ->
        defmodule InvalidAnnots do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            annotations: "not a map"
        end
      end

      # title
      assert_raise ArgumentError, ~r{title .* must be a non blank string}, fn ->
        defmodule InvalidTitle do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            title: ""
        end
      end

      # description
      assert_raise ArgumentError, ~r{description .* must be a non blank string}, fn ->
        defmodule InvalidDescr do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            description: ""
        end
      end
    end

    test "raise on invalid input_schema" do
      assert_raise ArgumentError, ~r{input_schema .* must be a map}, fn ->
        defmodule InvalidInputSchema do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: "not a map"
        end
      end
    end

    test "call will receive validated arguments automatically" do
      defmodule UseInputSchema do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          description: "some descr",
          input_schema: %{
            type: :object,
            properties: %{
              foo: %{type: :integer}
            }
          }

        # Use does not define validate request, it is automatically implemented
        # by "use"

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(UseInputSchema)

      # Valid request is ok

      valid_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => 123}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"foo" => 123}}} =
               Tool.call(tool, valid_req, build_channel())

      # invalid request will not hit the call callback if rejected

      bad_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => "not_an_int"}
        }
      }

      assert {:error, {:invalid_params, %JSV.ValidationError{}}} =
               Tool.call(tool, bad_req, build_channel())

      assert %{type: :object, properties: %{foo: %{type: :integer}}} =
               UseInputSchema.input_schema(nil)

      assert %MCP.Tool{
               _meta: nil,
               annotations: nil,
               description: "some descr",
               inputSchema: %{
                 "properties" => %{"foo" => %{"type" => "integer"}},
                 "type" => "object"
               },
               name: "some_name",
               outputSchema: nil,
               title: nil
             } == Tool.describe(UseInputSchema)
    end

    test "user defined validation will take precedence" do
      defmodule UseCustomValidator do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{
            type: :object,
            properties: %{
              foo: %{type: :integer}
            }
          }

        # ALLOW ANYTHING
        def validate_request(req, _) do
          {:ok, req}
        end

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(UseCustomValidator)

      # invalid request is allowed by user validator

      bad_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => "not_an_int"}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"foo" => "not_an_int"}}} =
               Tool.call(tool, bad_req, build_channel())
    end

    test "a manually defined validate_request is the one that is called" do
      tool = Tool.expand(ManualValidateRequestTool)

      # Arguments the schema would reject: foo must be an integer. The
      # schema-based validator would turn this into {:error, {:invalid_params,
      # _}} before call/3, so a successful result can only mean the manual
      # validator (which accepts anything) ran instead.
      bad_req = %MCP.CallToolRequest{
        id: 1,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => "not_an_int"}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"foo" => "not_an_int"}}} =
               Tool.call(tool, bad_req, build_channel())

      # And it was actually invoked. validate_request runs synchronously in this
      # process, so the message it sends to self/0 reaches the test process.
      assert_receive :validate_request_called
    end

    test "format validation is enabled by default" do
      defmodule UseDefaultFormats do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{
            type: :object,
            properties: %{
              when: %{type: :string, format: :"date-time"}
            },
            required: [:when]
          }

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(UseDefaultFormats)

      # A valid RFC-3339 date-time is accepted.

      valid_req = %MCP.CallToolRequest{
        id: 1,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"when" => "2026-05-20T12:34:56Z"}
        }
      }

      assert {:result,
              %MCP.CallToolResult{structuredContent: %{"when" => "2026-05-20T12:34:56Z"}}} =
               Tool.call(tool, valid_req, build_channel())

      # A string that doesn't match the format is rejected.

      bad_req = %MCP.CallToolRequest{
        id: 2,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"when" => "not a date"}
        }
      }

      assert {:error, {:invalid_params, %JSV.ValidationError{}}} =
               Tool.call(tool, bad_req, build_channel())
    end

    test "jsv_build_opts overrides the defaults" do
      defmodule UseCustomBuildOpts do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{
            type: :object,
            properties: %{
              when: %{type: :string, format: :"date-time"}
            },
            required: [:when]
          },
          jsv_build_opts: [formats: false]

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(UseCustomBuildOpts)

      # With formats: false, badly formatted strings are accepted.

      bad_req = %MCP.CallToolRequest{
        id: 1,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"when" => "not a date"}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"when" => "not a date"}}} =
               Tool.call(tool, bad_req, build_channel())
    end

    test "jsv_build_opts can be sourced from a module function" do
      defmodule BuildOptsProvider do
        def default_opts do
          [formats: false]
        end
      end

      defmodule UseModuleSourcedBuildOpts do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{
            type: :object,
            properties: %{
              when: %{type: :string, format: :"date-time"}
            },
            required: [:when]
          },
          jsv_build_opts: BuildOptsProvider.default_opts()

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(UseModuleSourcedBuildOpts)

      # With formats: false coming from the module function, badly formatted
      # strings are accepted.

      bad_req = %MCP.CallToolRequest{
        id: 1,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"when" => "not a date"}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"when" => "not a date"}}} =
               Tool.call(tool, bad_req, build_channel())
    end

    test "raise on invalid jsv_build_opts" do
      assert_raise ArgumentError, ~r{jsv_build_opts .* must be a keyword list}, fn ->
        defmodule InvalidBuildOpts do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: %{type: :object},
            jsv_build_opts: "not a keyword list"
        end
      end
    end

    test "raise on invalid jsv_build_opts with a custom validate_request" do
      assert_raise ArgumentError, ~r{jsv_build_opts .* must be a keyword list}, fn ->
        defmodule InvalidBuildOptsCustomValidate do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: %{type: :object},
            jsv_build_opts: "not a keyword list"

          def validate_request(req, _arg) do
            {:ok, req}
          end
        end
      end
    end

    test "raise when input_schema is given as option and defined by hand" do
      assert_raise ArgumentError, ~r{:input_schema.*input_schema/1}s, fn ->
        defmodule InputSchemaOptionAndFunction do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: %{type: :object}

          def input_schema(_arg) do
            %{type: :object}
          end
        end
      end
    end

    test "raise when output_schema is given as option and defined by hand" do
      assert_raise ArgumentError, ~r{:output_schema.*output_schema/1}s, fn ->
        defmodule OutputSchemaOptionAndFunction do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: %{type: :object},
            output_schema: %{type: :object}

          def output_schema(_arg) do
            %{type: :object}
          end
        end
      end
    end

    test "raise when cache_control is given as option and defined by hand" do
      assert_raise ArgumentError, ~r{:cache_control.*cache_control/1}s, fn ->
        defmodule CacheControlOptionAndFunction do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            input_schema: %{type: :object},
            cache_control: {:public, 1000}

          def cache_control(_arg) do
            {:private, 1000}
          end
        end
      end
    end

    test "output schema with use" do
      defmodule UseOutputSchema do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{type: :null},
          output_schema: %{
            type: :object,
            properties: %{
              result: %{type: :string}
            }
          }
      end

      # output_schema/1 callback returns the schema as-is
      assert %{
               type: :object,
               properties: %{result: %{type: :string}}
             } == UseOutputSchema.output_schema(nil)

      # Tool.describe should normalize the schema
      assert %MCP.Tool{
               _meta: nil,
               annotations: nil,
               description: nil,
               inputSchema: %{"type" => "null"},
               name: "some_name",
               outputSchema: %{
                 "properties" => %{"result" => %{"type" => "string"}},
                 "type" => "object"
               },
               title: nil
             } == Tool.describe(UseOutputSchema)
    end

    test "cache_control option generates the callback" do
      defmodule UseCacheControl do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{},
          cache_control: {:public, 60_000}
      end

      # The callback is generated from the option.
      assert {:public, 60_000} == UseCacheControl.cache_control(nil)

      # And the dispatcher returns it.
      tool = Tool.expand(UseCacheControl)
      assert {:public, 60_000} == Tool.cache_control(tool)
    end

    test "no cache_control option leaves the callback undefined" do
      defmodule UseNoCacheControl do
        use GenMCP.Suite.Tool,
          behaviour: false,
          name: "some_name",
          input_schema: %{}
      end

      # Nothing is generated when the option is absent: the optional callback is
      # left unimplemented rather than returning a default.
      tool = Tool.expand(UseNoCacheControl)
      refute function_exported?(UseNoCacheControl, :cache_control, 1)

      # The dispatcher falls back to the no-cache default.
      assert MCP.default_cache_control() == Tool.cache_control(tool)
    end

    test "raise on invalid cache_control" do
      assert_raise ArgumentError, ~r{cache_control .* must be a \{:public \| :private}, fn ->
        defmodule InvalidCacheControl do
          use GenMCP.Suite.Tool,
            behaviour: false,
            name: "foo",
            cache_control: {:public, -1}
        end
      end
    end
  end

  describe "without using macro" do
    test "defines nothing" do
      defmodule RawNothing do
        def info(_, _) do
          nil
        end
      end

      # Name should be defined
      assert_raise ArgumentError, ~r{must define a valid name}, fn ->
        Tool.describe(RawNothing)
      end
    end

    test "can pass info to 'use'" do
      defmodule RawName do
        def info(:name, _) do
          "foo"
        end

        def info(_, _) do
          nil
        end
      end

      # name is defined
      assert "foo" == RawName.info(:name, nil)

      # description is nil
      assert nil == RawName.info(:description, nil)
      assert nil == RawName.info(:annotations, nil)
      assert nil == RawName.info(:title, nil)

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(RawName)
      end
    end

    test "can override use" do
      # Compilation should put the generated heads after the user heads

      defmodule RawNameCustomDescr do
        def info(:name, _) do
          "bar"
        end

        def info(:description, _) do
          "descr"
        end

        def info(_, _) do
          nil
        end
      end

      # name is overriden
      assert "bar" == RawNameCustomDescr.info(:name, nil)

      # description is defined
      assert "descr" == RawNameCustomDescr.info(:description, nil)

      # still not defined
      assert nil == RawNameCustomDescr.info(:annotations, nil)
      assert nil == RawNameCustomDescr.info(:title, nil)

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(RawNameCustomDescr)
      end
    end

    test "supports annotations map in macro" do
      # Checks that maps get macro-escaped

      defmodule RawAnnots do
        def info(:name, _) do
          inspect(__MODULE__)
        end

        def info(:annotations, _) do
          %{
            destructiveHint: true,
            idempotentHint: true,
            openWorldHint: true,
            readOnlyHint: true,
            title: "hello"
          }
        end

        def info(_, _) do
          nil
        end
      end

      # input_schema should be defined
      assert_raise UndefinedFunctionError, ~r{input_schema/1 is undefined or private}, fn ->
        Tool.describe(RawAnnots)
      end
    end

    test "supports _meta map in raw module" do
      defmodule RawMeta do
        def info(:name, _) do
          "foo"
        end

        def info(:_meta, _) do
          %{"securitySchemes" => [%{"type" => "noauth"}]}
        end

        def info(_, _) do
          nil
        end

        def input_schema(_) do
          %{}
        end
      end

      assert %{"securitySchemes" => [%{"type" => "noauth"}]} == RawMeta.info(:_meta, nil)

      assert %MCP.Tool{
               _meta: %{"securitySchemes" => [%{"type" => "noauth"}]},
               annotations: nil,
               description: nil,
               inputSchema: %{},
               name: "foo",
               outputSchema: nil,
               title: nil
             } == Tool.describe(RawMeta)
    end

    test "validate_request is called if defined" do
      defmodule RawInputSchema do
        def info(:name, _) do
          "some_name"
        end

        def info(_, _) do
          nil
        end

        def input_schema(_) do
          # validate_request and input schema are user defined and not used at
          # the same time.
          #
          # input schema is called when describing a tool (MCP list tools
          # method), validate_request is called on tool call, if defined.
          #
          # So it's possible to have an input_schema that is not used in
          # validate_request if the users decide to validate the request by
          # other means (like using Ecto embedded schemas for instance.)
          %{type: :nothing_related}
        end

        def validate_request(req, _) do
          case(req.params.arguments) do
            %{"foo" => n} when is_integer(n) -> {:ok, req}
            _ -> {:error, :bad_int}
          end
        end

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(RawInputSchema)

      # Valid request is ok

      valid_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => 123}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"foo" => 123}}} =
               Tool.call(tool, valid_req, build_channel())

      # invalid request will not hit the call callback if rejected

      bad_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => "not_an_int"}
        }
      }

      assert {:error, {:invalid_params, :bad_int}} =
               Tool.call(tool, bad_req, build_channel())

      assert %{type: :nothing_related} =
               RawInputSchema.input_schema(nil)

      assert %MCP.Tool{
               _meta: nil,
               annotations: nil,
               description: nil,
               inputSchema: %{
                 "type" => "nothing_related"
               },
               name: "some_name",
               outputSchema: nil,
               title: nil
             } == Tool.describe(RawInputSchema)
    end

    test "call will not be validated without defining validate_request" do
      defmodule RawCustomValidator do
        def info(:name, _) do
          "some_name"
        end

        def info(_, _) do
          nil
        end

        def call(req, _channel, _) do
          {:result, MCP.call_tool_result(_data: req.params.arguments)}
        end
      end

      tool = Tool.expand(RawCustomValidator)

      # invalid request is allowed by user validator

      bad_req = %MCP.CallToolRequest{
        id: 1001,
        params: %MCP.CallToolRequestParams{
          _meta: nil,
          name: "some_name",
          arguments: %{"foo" => "not_an_int"}
        }
      }

      assert {:result, %MCP.CallToolResult{structuredContent: %{"foo" => "not_an_int"}}} =
               Tool.call(tool, bad_req, build_channel())
    end

    test "output schema with raw module" do
      defmodule RawOutputSchema do
        def info(:name, _) do
          "some_name"
        end

        def info(_, _) do
          nil
        end

        def input_schema(_) do
          nil
        end

        def output_schema(_) do
          %{
            type: :object,
            properties: %{
              result: %{type: :string}
            }
          }
        end
      end

      # output_schema/1 callback should return the schema as-is
      assert %{
               type: :object,
               properties: %{result: %{type: :string}}
             } == RawOutputSchema.output_schema(nil)

      # Tool.describe should normalize the schema
      assert %MCP.Tool{
               _meta: nil,
               annotations: nil,
               description: nil,
               inputSchema: nil,
               name: "some_name",
               outputSchema: %{
                 "properties" => %{"result" => %{"type" => "string"}},
                 "type" => "object"
               },
               title: nil
             } == Tool.describe(RawOutputSchema)
    end
  end

  describe "encoding errors" do
    test "invalid params errors" do
      # Custom message

      assert {200, %{code: -32_602, message: "Invalid Parameters: some string"}} =
               check_error({:invalid_params, "some string"})

      # JSV Validation

      jsv_root = JSV.build!(%{type: :integer})
      {:error, jsv_err} = JSV.validate("not_an_int", jsv_root)

      assert {200,
              %{
                code: -32_602,
                data: %{
                  valid: false,
                  details: [
                    %{
                      errors: [%{message: "value is not of type integer"}],
                      valid: false
                    }
                  ]
                },
                message: "Invalid Parameters: value is not of type integer"
              }} = check_error({:invalid_params, jsv_err})

      # Any term
      #
      # Testing with a pid, we do not return the data
      assert {200, %{code: -32_602, message: "Invalid Parameters"}} ==
               check_error({:invalid_params, self()})
    end
  end

  describe "JSV integration" do
    test "module based schema is exported" do
      defmodule MyTool do
        # The first thing to notice is while `defschema Args` is defined later
        # than `input_schema: Args`, it still works, because `use
        # GenMCP.Suite.Tool` defines callbacks in @before_compile, after the
        # `defschema` is called, and Elixir is not hygienic here.

        use GenMCP.Suite.Tool, name: "some_tool", input_schema: Args
        use JSV.Schema

        defschema Args, name: string(), age: integer()
      end

      assert %{
               "title" => "Args",
               "type" => "object",
               "properties" => %{
                 "age" => %{"type" => "integer"},
                 "name" => %{"type" => "string"}
               },
               "required" => ["name", "age"]
             } ==
               Tool.describe(MyTool).inputSchema
    end

    test "self-contained schemas" do
      # Module based schemas can use other modules as sub schemas. We must
      # export schemas that contain all the definitions.

      defmodule UsesModuleSubschemas do
        use GenMCP.Suite.Tool, name: "some_tool", input_schema: InputParent
        use JSV.Schema

        defschema InputChild, name: string()
        defschema InputParent, names: array_of(InputChild)

        def output_schema(_) do
          %{"properties" => %{"foo" => %{anyOf: [InputParent, InputChild]}}}
        end
      end

      description = Tool.describe(UsesModuleSubschemas)

      assert %{
               "$defs" => %{
                 "InputChild" => %{
                   "properties" => %{"name" => %{"type" => "string"}},
                   "required" => ["name"],
                   "title" => "InputChild",
                   "type" => "object"
                 }
               },
               "properties" => %{
                 "names" => %{
                   "items" => %{"$ref" => "#/$defs/InputChild"},
                   "type" => "array"
                 }
               },
               "required" => ["names"],
               "title" => "InputParent",
               "type" => "object"
             } == description.inputSchema

      assert %{
               "$defs" => %{
                 "InputChild" => %{
                   "properties" => %{"name" => %{"type" => "string"}},
                   "required" => ["name"],
                   "title" => "InputChild",
                   "type" => "object"
                 },
                 "InputParent" => %{
                   "properties" => %{
                     "names" => %{
                       "items" => %{"$ref" => "#/$defs/InputChild"},
                       "type" => "array"
                     }
                   },
                   "required" => ["names"],
                   "title" => "InputParent",
                   "type" => "object"
                 }
               },
               "properties" => %{
                 "foo" => %{
                   "anyOf" => [
                     %{"$ref" => "#/$defs/InputParent"},
                     %{"$ref" => "#/$defs/InputChild"}
                   ]
                 }
               }
             } = description.outputSchema
    end
  end

  describe "compile-time schema warnings" do
    defp compile_tool(source) do
      Code.with_diagnostics(fn ->
        try do
          {:ok, Code.compile_string(source, "lib/some_tool.ex")}
        rescue
          e -> {:error, e, __STACKTRACE__}
        end
      end)
    end

    defp compile_diagnostics(source) do
      {result, diagnostics} = compile_tool(source)

      case result do
        {:ok, _} ->
          diagnostics

        {:error, e, stacktrace} ->
          flunk("""
          Could not compile:

          #{source}

          Diagnostics:

          #{Enum.map_join(diagnostics, "\n", &format_diagnostic/1)}

          Exception:

          #{Exception.format(:error, e, stacktrace)}
          """)
      end
    end

    defp format_diagnostic(diagnostic) do
      %{severity: severity, message: message, position: position} = diagnostic
      "#{severity} at #{inspect(position)}: #{message}"
    end

    defp assert_warned_at(diagnostics, module_name, line) do
      message = assert_single_warning_at(diagnostics, line)
      assert message =~ "Module #{module_name} found in schema does not exist"
    end

    defp assert_single_warning_at(diagnostics, line) do
      assert [%{severity: :warning, message: message, stacktrace: [{_, _, _, location} | _]}] =
               diagnostics

      assert ~c"lib/some_tool.ex" == Keyword.fetch!(location, :file)
      assert line == Keyword.fetch!(location, :line)
      message
    end

    test "jsv_build_opts without input_schema warns at the use line" do
      diagnostics =
        compile_diagnostics("""
        defmodule GenMCP.Suite.ToolTest.UnusedBuildOptsNoSchemas do
          use GenMCP.Suite.Tool,
            name: "some_tool",
            jsv_build_opts: [formats: false]

          @impl true
          def input_schema(_arg), do: %{type: :object}

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      message = assert_single_warning_at(diagnostics, 2)
      assert message =~ "jsv_build_opts"
    end

    test "jsv_build_opts with input_schema and a custom validate_request warns at the use line" do
      diagnostics =
        compile_diagnostics("""
        defmodule GenMCP.Suite.ToolTest.UnusedBuildOptsCustomValidate do
          use GenMCP.Suite.Tool,
            name: "some_tool",
            input_schema: %{type: :object},
            jsv_build_opts: [formats: false]

          @impl true
          def validate_request(req, _arg), do: {:ok, req}

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      message = assert_single_warning_at(diagnostics, 2)
      assert message =~ "jsv_build_opts"
    end

    test "unresolved module in output schema warns at the use line" do
      diagnostics =
        compile_diagnostics("""
        defmodule GenMCP.Suite.ToolTest.UnresolvedOutput do
          use JSV.Schema

          use GenMCP.Suite.Tool,
            name: "some_tool",
            input_schema: %{type: :object},
            output_schema: Output

          defschema Output, status: Status
          defschema Status, %{type: :object, properties: %{state: string()}}

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      assert_warned_at(diagnostics, "Status", 4)

      {description, diagnostics} =
        Code.with_diagnostics(fn -> Tool.describe(GenMCP.Suite.ToolTest.UnresolvedOutput) end)

      assert [] == diagnostics

      assert %{"properties" => %{"status" => "Elixir.Status"}} = description.outputSchema
    end

    test "unresolved module in input schema warns at the use line and fails to compile" do
      {result, diagnostics} =
        compile_tool("""
        defmodule GenMCP.Suite.ToolTest.UnresolvedInput do
          use GenMCP.Suite.Tool,
            name: "some_tool",
            input_schema: %{type: :object, properties: %{kind: Kind}}

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      assert {:error, %JSV.BuildError{} = e, _stacktrace} = result
      assert Exception.message(e) =~ "module Kind at #/properties/kind"
      assert_warned_at(diagnostics, "Kind", 2)
    end

    test "jsv_build_opts warnings config silences input schema warnings" do
      {result, diagnostics} =
        compile_tool("""
        defmodule GenMCP.Suite.ToolTest.SilencedInput do
          use GenMCP.Suite.Tool,
            name: "some_tool",
            input_schema: %{type: :object, properties: %{kind: Kind}},
            jsv_build_opts: [warnings: {:silence, [unresolved_module: Kind]}]

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      assert {:error, %JSV.BuildError{}, _stacktrace} = result
      assert [] == diagnostics
    end

    test "resolved module schemas compile without warnings" do
      diagnostics =
        compile_diagnostics("""
        defmodule GenMCP.Suite.ToolTest.ResolvedSchemas do
          use JSV.Schema

          use GenMCP.Suite.Tool,
            name: "some_tool",
            input_schema: Input,
            output_schema: Output

          defschema Input, id: string()
          defschema Status, state: string()
          defschema Output, status: Status

          @impl true
          def call(_req, _channel, _arg), do: {:error, :unused}
        end
        """)

      assert [] == diagnostics
    end

    test "output schema from use is described without cast keywords" do
      compile_diagnostics("""
      defmodule GenMCP.Suite.ToolTest.CastOutput do
        use JSV.Schema

        use GenMCP.Suite.Tool,
          name: "some_tool",
          input_schema: %{type: :object},
          output_schema: Output

        defschema Status, state: string()
        defschema Output, status: Status

        @impl true
        def call(_req, _channel, _arg), do: {:error, :unused}
      end
      """)

      mod = Module.concat(__MODULE__, CastOutput)

      assert Module.concat(mod, Output) == mod.output_schema(nil)

      assert %{
               "$defs" => %{
                 "Status" => %{
                   "properties" => %{"state" => %{"type" => "string"}},
                   "required" => ["state"],
                   "title" => "Status",
                   "type" => "object"
                 }
               },
               "properties" => %{"status" => %{"$ref" => "#/$defs/Status"}},
               "required" => ["status"],
               "title" => "Output",
               "type" => "object"
             } == Tool.describe(mod).outputSchema
    end
  end
end
