using System;

namespace XrmPluginCore.CustomApis
{
	internal class CustomApiRegistration
	{
		public CustomApiRegistration(CustomApiConfigBuilder customApiConfig, Action<IExtendedServiceProvider> action)
		{
			ConfigBuilder = customApiConfig;
			Action = action;
		}

		/// <summary>
		/// Creates a registration that defers to a source-generated ActionWrapper, discovered by naming
		/// convention from the (sanitized) API name. The optional method name is only for diagnostics.
		/// </summary>
		public CustomApiRegistration(CustomApiConfigBuilder customApiConfig, string handlerMethodName)
		{
			ConfigBuilder = customApiConfig;
			Action = null;
			HandlerMethodName = handlerMethodName;
		}

		public CustomApiConfigBuilder ConfigBuilder { get; set; }

		public Action<IExtendedServiceProvider> Action { get; set; }

		public string HandlerMethodName { get; }
	}
}
