using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp.Syntax;
using System.Collections.Generic;

namespace XrmPluginCore.SourceGenerator.Helpers;

/// <summary>
/// Shared utilities for analyzing type-safe Custom API registrations
/// (<c>RegisterAPI&lt;TService&gt;(name, handlerMethodName)</c>) and their fluent
/// <c>AddRequestParameter</c>/<c>AddResponseProperty</c> chains. Mirrors <see cref="RegisterStepHelper"/>.
/// </summary>
internal static class RegisterApiHelper
{
	/// <summary>
	/// Checks if an invocation is a generic <c>RegisterAPI&lt;TService&gt;(...)</c> call and extracts the generic name.
	/// </summary>
	public static bool IsRegisterApiCall(InvocationExpressionSyntax invocation, out GenericNameSyntax genericName)
	{
		genericName = GetGenericName(invocation);
		return genericName != null && genericName.Identifier.Text == Constants.RegisterApiMethodName;
	}

	/// <summary>
	/// Gets the GenericNameSyntax from a RegisterAPI call (handles <c>this.RegisterAPI</c> and bare forms).
	/// </summary>
	public static GenericNameSyntax GetGenericName(InvocationExpressionSyntax invocation)
	{
		if (invocation.Expression is MemberAccessExpressionSyntax memberAccess &&
			memberAccess.Name is GenericNameSyntax generic)
		{
			return generic;
		}

		if (invocation.Expression is GenericNameSyntax directGeneric)
		{
			return directGeneric;
		}

		return null;
	}

	/// <summary>
	/// Determines whether the invocation binds to a generated handler (method name or method selector).
	/// </summary>
	public static bool IsTypedHandlerOverload(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
	{
		var method = ArgumentBinder.ResolveMethod(invocation, semanticModel);
		return method != null
			&& method.Parameters.Length == 2
			&& (method.Parameters[1].Type.SpecialType == SpecialType.System_String
				|| method.Parameters[1].Name == Constants.ParameterHandlerSelector);
	}

	/// <summary>
	/// Determines whether the invocation binds to a generic action overload
	/// <c>RegisterAPI&lt;TService&gt;(string name, Action&lt;TService&gt; action)</c> (vs the typed handler-name
	/// overload). This is the overload that does NOT generate request/response DTOs.
	/// </summary>
	public static bool IsActionOverload(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
	{
		var method = ArgumentBinder.ResolveMethod(invocation, semanticModel);
		return method != null
			&& method.Parameters.Length == 2
			&& method.Parameters[1].Type.TypeKind == TypeKind.Delegate
			&& method.Parameters[1].Name == Constants.ParameterAction;
	}

	/// <summary>
	/// Returns the <c>name</c> argument expression, resolved by parameter name (so named/reordered
	/// arguments are honored). Returns null when absent.
	/// </summary>
	public static ExpressionSyntax GetNameArgument(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
		=> ArgumentBinder.GetArgument(invocation, semanticModel, Constants.ParameterName);

	/// <summary>
	/// Returns the <c>action</c> argument expression (the delegate/lambda), resolved by parameter name.
	/// Returns null when absent.
	/// </summary>
	public static ExpressionSyntax GetActionArgument(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
		=> ArgumentBinder.GetArgument(invocation, semanticModel, Constants.ParameterAction);

	/// <summary>
	/// Returns the handler name or selector argument expression, resolved by parameter name. Returns null
	/// when absent.
	/// </summary>
	public static ExpressionSyntax GetHandlerArgument(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
	{
		var arguments = ArgumentBinder.Bind(invocation, semanticModel);
		return arguments.TryGetValue(Constants.ParameterHandlerMethodName, out var handler)
			|| arguments.TryGetValue(Constants.ParameterHandlerSelector, out handler) ? handler : null;
	}

	/// <summary>
	/// Resolves the <c>name</c> argument as a compile-time constant string. Returns null when it is not a
	/// constant.
	/// </summary>
	public static string GetApiName(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
	{
		var nameArgument = GetNameArgument(invocation, semanticModel);
		if (nameArgument == null)
		{
			return null;
		}

		var constant = semanticModel.GetConstantValue(nameArgument);
		return constant.HasValue ? constant.Value as string : null;
	}

	/// <summary>
	/// Extracts the handler method name from a direct selector, nameof or string literal.
	/// </summary>
	public static string GetHandlerMethodName(InvocationExpressionSyntax invocation, SemanticModel semanticModel)
	{
		return RegisterStepHelper.GetMethodName(GetHandlerArgument(invocation, semanticModel));
	}

	/// <summary>
	/// Resolves the service type (the single generic argument) of a RegisterAPI call.
	/// </summary>
	public static ITypeSymbol GetServiceType(GenericNameSyntax genericName, SemanticModel semanticModel)
	{
		if (genericName == null || genericName.TypeArgumentList.Arguments.Count < 1)
		{
			return null;
		}

		return semanticModel.GetTypeInfo(genericName.TypeArgumentList.Arguments[0]).Type;
	}

	/// <summary>
	/// Finds all AddRequestParameter/AddResponseProperty invocations chained to a RegisterAPI call,
	/// in source order.
	/// </summary>
	public static IEnumerable<InvocationExpressionSyntax> FindParameterInvocations(InvocationExpressionSyntax registerApiInvocation)
	{
		var parent = registerApiInvocation.Parent;
		while (parent != null)
		{
			if (parent is InvocationExpressionSyntax invocation &&
				invocation.Expression is MemberAccessExpressionSyntax memberAccess)
			{
				var methodName = memberAccess.Name.Identifier.Text;
				if (methodName == Constants.AddRequestParameterMethodName ||
					methodName == Constants.AddResponsePropertyMethodName)
				{
					yield return invocation;
				}
			}
			parent = parent.Parent;
		}
	}

	/// <summary>
	/// Counts the request parameters and response properties declared in the fluent chain.
	/// </summary>
	public static (bool hasRequest, bool hasResponse) CheckForParameters(InvocationExpressionSyntax registerApiInvocation)
	{
		var hasRequest = false;
		var hasResponse = false;

		foreach (var invocation in FindParameterInvocations(registerApiInvocation))
		{
			var methodName = ((MemberAccessExpressionSyntax)invocation.Expression).Name.Identifier.Text;
			if (methodName == Constants.AddRequestParameterMethodName)
			{
				hasRequest = true;
			}
			else if (methodName == Constants.AddResponsePropertyMethodName)
			{
				hasResponse = true;
			}
		}

		return (hasRequest, hasResponse);
	}
}
