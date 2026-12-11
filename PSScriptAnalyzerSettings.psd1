@{
    Severity = @('Error', 'Warning')
    ExcludeRules = @(
        # This is an interactive console rescue tool.
        'PSAvoidUsingWriteHost',
        # Mutating actions use -DryRun / -Yes and their own confirmations.
        'PSUseShouldProcessForStateChangingFunctions',
        # The token-authenticated shell channel intentionally evaluates commands.
        'PSAvoidUsingInvokeExpression',
        # Function nouns such as NetInfs/Adapters are intentionally plural.
        'PSUseSingularNouns',
        # Verb compliance is enforced by the test suite.
        'PSUseApprovedVerbs',
        # Best-effort cleanup intentionally uses empty catch blocks.
        'PSAvoidUsingEmptyCatchBlock',
        'PSAvoidUsingPositionalParameters',
        'PSUseDeclaredVarsMoreThanAssignments',
        'PSReviewUnusedParameter',
        # Random rescue-account passwords are converted from plain text by design.
        'PSAvoidUsingConvertToSecureStringWithPlainText',
        'PSAvoidUsingPlainTextForPassword',
        'PSAvoidUsingUsernameAndPasswordParams',
        # Start-Job uses param()+ArgumentList intentionally (PS 5.1 compatible).
        'PSUseUsingScopeModifierInNewRunspaces',
        # The module intentionally exports its whole function surface.
        'PSUseToExportFieldsInManifest',
        # We write BOM explicitly; the test suite enforces it.
        'PSUseBOMForUnicodeEncodedFile'
    )
}
