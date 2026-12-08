using Microsoft.Data.SqlClient;

namespace Smog.Web.Infrastructure.Data;

/// <summary>Base type for errors the stored procedures raise on purpose (THROW 501xx) and the application shows to the user.</summary>
public abstract class SmogDataException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>50100: the record does not exist or row-level security hides it. Shown as 404 so hidden records are not disclosed.</summary>
public sealed class RecordNotFoundException(string message, Exception? inner = null) : SmogDataException(message, inner);

/// <summary>50101: the record changed since the user loaded it.</summary>
public sealed class ConcurrencyConflictException(string message, Exception? inner = null) : SmogDataException(message, inner);

/// <summary>50102 or 33504: the user's role or county assignment does not permit the action.</summary>
public sealed class AccessDeniedException(string message, Exception? inner = null) : SmogDataException(message, inner);

/// <summary>50104: a per-user quota was reached (for example, SSN reveals). Shown as 429.</summary>
public sealed class QuotaExceededException(string message, Exception? inner = null) : SmogDataException(message, inner);

/// <summary>50103, 50000 or a unique-key violation: the request breaks a business rule.</summary>
public sealed class BusinessRuleException(string message, Exception? inner = null) : SmogDataException(message, inner);

public static class DbErrors
{
    /// <summary>Runs a database call and translates the procedures' deliberate errors into typed exceptions.</summary>
    public static async Task<T> Translate<T>(Func<Task<T>> action)
    {
        try
        {
            return await action();
        }
        catch (SqlException ex) when (Map(ex) is { } mapped)
        {
            throw mapped;
        }
    }

    public static async Task Translate(Func<Task> action)
    {
        try
        {
            await action();
        }
        catch (SqlException ex) when (Map(ex) is { } mapped)
        {
            throw mapped;
        }
    }

    public static SmogDataException? Map(SqlException ex) => ex.Number switch
    {
        50100 => new RecordNotFoundException(ex.Message, ex),
        50101 => new ConcurrencyConflictException(ex.Message, ex),
        50102 => new AccessDeniedException(ex.Message, ex),
        // Row-level security block predicate: the write would put a record in a county the user cannot see.
        33504 => new AccessDeniedException("You can only create or change records in counties assigned to you.", ex),
        50104 => new QuotaExceededException(ex.Message, ex),
        50103 or 50000 => new BusinessRuleException(ex.Message, ex),
        2601 or 2627 => new BusinessRuleException("A record with that number already exists.", ex),
        547 => new BusinessRuleException("The record refers to something that does not exist.", ex),
        _ => null,
    };
}
